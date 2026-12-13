# InfraOpsX — Pre-Deployment Engineering Audit (Phase N1)

**Audit Date:** 2026-12-13  
**Scope:** Full production-readiness and DevSecOps audit of `/home/kalu/Coding/infraopsx` prior to first AWS deployment (Phases B–M).  
**Environment Constraints:** No AWS resources, IAM roles, GitHub Environments, or Atlantis servers exist or were provisioned. Local verification ran against Node.js `v22.24.0`, npm `10.9.9`, Terraform `v1.16.0`, Docker `29.10.1`, and Docker Compose `5.8.1`. `gitleaks`, `trivy`, `checkov`, and `tflint` were **not installed** in this local environment.

---

## Executive Summary & Dev Deployment Decision

**Recommendation: NO-GO for immediate automated/CI-driven Dev deployment (CONDITIONAL GO only after resolving remaining deployment blockers).**

The application codebase, Docker multi-stage build, Compose hardening, and core Terraform three-tier isolation are well-structured and pass all local functional tests (`npm run lint`, 13 Jest unit tests, `npm audit`, `terraform validate`, `static-terraform-plan.sh`, and `scripts/test-compose.sh`). However, the audit uncovered **critical pre-deployment blockers** that would cause the first AWS bootstrap, CI checks, or Dev deployment to fail before reaching a healthy state.

Several safe, deterministic bugs were **fixed during this audit** (listed under *Fixes Applied During Audit*), while structural/policy blockers remain open for owner decision and AWS/GitHub setup.

---

## 1. Deployment Blockers (Must Resolve Before First Dev Deploy)

| ID | Blocker | Impact | Status |
|---|---|---|---|
| **BLK-01** | **Missing Amazon RDS CA trust in Node.js runtime (`node:22-alpine`)** | `database.js` and `provision-db-user.js` enforce `ssl: { rejectUnauthorized: true }`, which fails with `self-signed certificate in certificate chain` against AWS RDS because `node:22-alpine` only ships public Amazon Root CA 1–4, not the RDS Root CA bundle. | **Fixed** in `user-data.sh.tftpl` and `migrate.js` |
| **BLK-02** | **IAM `Project` tag case mismatch & missing `iam:PassRole` in `bootstrap/main.tf`** | `aws_launch_template.this` sets `Project = "infraopsx"` (overriding `default_tags` `"InfraOpsX"`), causing `ec2:CreateLaunchTemplateVersion` (`Condition: Project = "InfraOpsX"`) to fail with `AccessDenied`. Inheriting the instance profile also requires scoped `iam:PassRole`. | **Fixed** in `bootstrap/main.tf` |
| **BLK-03** | **Circular dependency between Terraform initial apply and ECR image push** | `infrastructure/environments/dev` creates the ECR repo `infraopsx/dev/api` AND immediately boots an ASG (`desired_capacity = 1`, `wait_for_capacity_timeout = "10m"`) requiring a pre-existing `app_image_uri` digest in that ECR repo. `app-cd.yml` cannot push until ECR exists, and `deploy.sh` expects the ASG and SSM parameter to already exist. | **Fixed in Phase N2** (two-stage provisioning: `app_image_uri = null` sets ASG capacity `0`; Stage 2 scales from `0` after ECR push) |
| **BLK-04** | **`terraform-checks.yml` `static-terraform-plan.sh` path mismatch** | `static-terraform-plan.sh` writes to `$RUNNER_TEMP/infraopsx-<env>.plan`, while `terraform-checks.yml` read `/tmp/infraopsx-<env>.plan`, failing `terraform show -json` on every GitHub Actions run. | **Fixed** in `.github/workflows/terraform-checks.yml` |
| **BLK-05** | **Checkov (`soft_fail: false`) in `terraform-checks.yml` and `atlantis.yaml` has unmitigated findings** | Blocking Checkov checks (S3 access logging/replication/KMS/lifecycle, VPC flow logs, default SG restriction, public subnet IP auto-assign, ALB access logs/HTTP-only/WAF, CloudWatch/SNS/ECR KMS, EC2 EBS encryption) will fail CI/Atlantis on the first PR until mitigated or explicitly suppressed with rationale. | **Fixed in Phase N2** (`bridgecrew/checkov`: 222 passed, 0 failed, 45 documented scoped skips) |
| **BLK-06** | **Git branch mismatch (`main` tracking `origin/master`)** | All workflows (`app-ci.yml`, `app-cd.yml`, `terraform-checks.yml`) and `atlantis/repos.yaml.example` trigger on `main`, while remote `origin` defaults to `master`. Workflows will not trigger on `origin/master`. | **Open** (owner remote migration required) |
| **BLK-07** | **GitHub Environments (`dev`, `test`, `prod`), `AWS_ACCOUNT_ID`, `AWS_ROLE_ARN`, and `TF_STATE_BUCKET` unconfigured** | `app-cd.yml` OIDC authentication and Terraform S3 backend cannot initialize or assume AWS roles until `bootstrap` is applied and GitHub repository/environment variables are populated. | **Open** (external setup) |

---

## 2. Prioritized Findings

### Critical Issues

1. **C-01 — Node.js `node:22-alpine` Lacks Amazon RDS Root CA Certificates (Fixed)**
   - **Location:** `application/src/config/database.js`, `application/scripts/provision-db-user.js`, `application/scripts/migrate.js`, `infrastructure/modules/compute/templates/user-data.sh.tftpl`
   - **Verification:** Inspected `tls.rootCertificates` inside `node:22-alpine` via `openssl`/Node `X509Certificate`; only `Amazon Root CA 1–4` exist.
   - **Impact:** On EC2 boot, `provision-db-user.js` and `server.js` (`NODE_ENV=production`) would fail TLS verification against RDS PostgreSQL.
   - **Fix Applied:** Updated `user-data.sh.tftpl` to download `https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem` to `/etc/pki/infraopsx/rds-global-bundle.pem` (`0444`), bind-mount it read-only into both containers, and set `NODE_EXTRA_CA_CERTS=/etc/ssl/certs/rds-global-bundle.pem`. Aligned `migrate.js` SSL behavior with `database.js`.

2. **C-02 — Bootstrap IAM Policy Tag Case Mismatch & Missing `iam:PassRole` (Fixed)**
   - **Location:** `infrastructure/bootstrap/main.tf` (line 82), `infrastructure/modules/compute/main.tf` (line 70)
   - **Detail:** `aws_launch_template.this` receives `Project = "infraopsx"` (from `var.name`), overriding `default_tags` (`Project = "InfraOpsX"`). AWS IAM `StringEquals` is case-sensitive, so `ec2:CreateLaunchTemplateVersion` would be denied on every deploy. Additionally, inheriting `iam_instance_profile` via `--source-version` requires `iam:PassRole` to `ec2.amazonaws.com`.
   - **Fix Applied:** Updated `bootstrap/main.tf` to permit `["infraopsx", "InfraOpsX"]` on `ec2:ResourceTag/Project` and added `iam:PassRole` scoped strictly to `arn:aws:iam::<account>:role/infraopsx-<env>-ec2` with `iam:PassedToService = "ec2.amazonaws.com"`.

3. **C-03 — Circular Bootstrap Dependency (ECR Repository vs Initial ASG Image Digest) (Open)**
   - **Location:** `infrastructure/modules/platform/main.tf`, `infrastructure/modules/registry/main.tf`, `infrastructure/modules/compute/main.tf`, `.github/workflows/app-cd.yml`
   - **Detail:** Terraform environment roots create the ECR repo and immediately launch an ASG requiring a real SHA-256 digest in that ECR repo (`wait_for_capacity_timeout = "10m"`), while `app-cd.yml` expects both ECR and the ASG/SSM parameter to already exist.
   - **Recommended Fix:** Either move ECR repositories (`module.registry`) into `infrastructure/bootstrap` (or an independent stateful base stack) OR document and execute a 2-step first-time bootstrap: (1) `terraform apply -target=module.platform.module.registry`, (2) build/push initial image to ECR and set `app_image_uri` to its digest, (3) run full `terraform apply`.

4. **C-04 — `AutoRollback: true` + SSM `/infraopsx/<env>/app-image` Ordering Defect (Open)**
   - **Location:** `scripts/deploy.sh` (lines 31–41), `scripts/deploy-common.sh` (lines 62–78)
   - **Detail:** `deploy.sh` overwrites SSM `/infraopsx/<env>/app-image` with the **new** image URI before starting ASG Instance Refresh (`AutoRollback: true`). If the new instance fails health checks, AWS ASG auto-rolls back to the previous Launch Template version—whose `user-data.sh` still reads `/infraopsx/<env>/app-image` from SSM and therefore launches another instance running the **broken** image! Only after AWS's auto-rollback times out/finishes does `deploy.sh` restore SSM and launch a second Instance Refresh via `rollback.sh`.
   - **Recommended Fix:** Embed the target immutable `IMAGE_URI` directly into Launch Template `UserData` (or a versioned LT tag/parameter) when `deploy-common.sh` calls `create-launch-template-version`, OR set `AutoRollback: false` in `start-instance-refresh` so `deploy.sh` + `rollback.sh` handle SSM-backed rollback immediately without a 10-minute wasted AWS auto-rollback cycle.

5. **C-05 — Checkov (`soft_fail: false`) Unresolved Violations Will Block Terraform CI & Atlantis (Open)**
   - **Location:** `.github/workflows/terraform-checks.yml` (line 53), `atlantis.yaml` (line 54), `infrastructure/**`
   - **Detail:** `terraform-checks.yml` runs `checkov -d infrastructure --framework terraform` with `soft_fail: false` and no `.checkov.yaml` or inline `#checkov:skip` justifications. Multiple standard Checkov checks fail against the current code (see Section 4).
   - **Recommended Fix:** Remediate low-cost/free findings (EBS encryption on Launch Template, `aws_default_security_group` lockdown, `map_public_ip_on_launch = false` on public subnets, KMS key policy, S3 lifecycle rule, RDS `rds.force_ssl` parameter group) and add documented `.checkov.yaml` or inline `#checkov:skip` annotations with architectural rationale for intentionally omitted costly controls (WAF, cross-region S3 replication, Dev/Test HTTP ALB, single-NAT Dev/Test).

---

### High-Priority Issues

1. **H-01 — `terraform-checks.yml` Plan Output Path Mismatch (`RUNNER_TEMP` vs `/tmp`) (Fixed)**
   - **Location:** `.github/workflows/terraform-checks.yml` (lines 58, 64), `scripts/static-terraform-plan.sh` (line 46)
   - **Fix Applied:** Updated `terraform-checks.yml` to reference `${{ runner.temp }}/infraopsx-${{ matrix.environment }}.plan` and `.json`, and added an `EXIT` cleanup trap in `static-terraform-plan.sh`.

2. **H-02 — Prod Health Validation in `deploy-common.sh` Fails ACM TLS Hostname Verification (Open)**
   - **Location:** `scripts/deploy-common.sh` (lines 82–94)
   - **Detail:** For `prod`, `deploy-common.sh` sets `api_url="https://$lb_dns"` (`*.ap-south-1.elb.amazonaws.com`). ACM certificates cannot be issued for AWS ELB default DNS names; therefore `curl --fail https://$lb_dns/ready` will fail TLS certificate subject verification against a custom-domain certificate. Additionally, if `alb_ingress_cidrs` is restricted away from `0.0.0.0/0`, GitHub-hosted runners will be blocked from reaching the ALB at all.
   - **Recommended Fix:** Accept an optional custom `API_BASE_URL` (for Prod custom DNS) or validate target health via AWS ELB/ASG APIs + SSM Run Command / internal check rather than relying on public `curl` to `elb.amazonaws.com` over HTTPS.

3. **H-03 — `app-cd.yml` `workflow_run` Trigger Missing Push/Same-Repo Guard (Fixed)**
   - **Location:** `.github/workflows/app-cd.yml` (lines 20, 83, 138)
   - **Detail:** `workflow_run` fires for both `push` and `pull_request` events of `Application CI`. Checking only `conclusion == 'success'` risked triggering CD if a PR from a fork branch named `main` completed `Application CI`.
   - **Fix Applied:** Restricted job conditions to `github.event.workflow_run.conclusion == 'success' && github.event.workflow_run.event == 'push' && github.event.workflow_run.head_repository.full_name == github.repository`, and added digest validation (`[[ "$digest" == sha256:* ]]`) after `aws ecr describe-images`.

4. **H-04 — `app-cd.yml` Rebuilds Image 3 Times & Uses Single Global Concurrency Group (Open)**
   - **Location:** `.github/workflows/app-cd.yml` (lines 12–14, 52, 107, 163)
   - **Detail:** (a) Each environment job runs `docker build --pull`, meaning Prod can receive a different base-image digest hours/days later than what was verified in Dev/Test. (b) A single `concurrency: group: infraopsx-production-deployment` across all jobs blocks Dev/Test deployments while Prod awaits manual approval and drops intermediate queued runs if >1 commit lands on `main`.
   - **Recommended Fix:** Build and scan once, push to Dev (or a shared artifact/registry), promote/re-tag or pull-and-push the exact tested digest across Test/Prod, and scope concurrency per environment or use `cancel-in-progress: false` per environment job.

5. **H-05 — Dev/Test Instance Refresh `min_healthy_percentage = 50` Causes 100% Downtime at `desired_capacity = 1` (Open)**
   - **Location:** `infrastructure/modules/compute/main.tf` (line 124), `scripts/deploy-common.sh` (line 63)
   - **Detail:** With `desired_capacity = 1` in Dev/Test, `floor(1 * 50 / 100) = 0`, allowing AWS to terminate the sole instance before the replacement is healthy.
   - **Recommended Fix:** Configure `min_healthy_percentage = 100` with `max_healthy_percentage = 200` (supported by `app_max_size = 2`) for zero-downtime rolling replacements, or document the expected Dev/Test rollout downtime.

6. **H-06 — `user-data.sh.tftpl` Uses `--log-driver none` Without Error Capture on `provision-db-user.js` (Open)**
   - **Location:** `infrastructure/modules/compute/templates/user-data.sh.tftpl` (line 41)
   - **Detail:** `--log-driver none` prevents credential leaks to CloudWatch/Docker logs, but it also suppresses container stderr/stdout completely from `/var/log/infraopsx-bootstrap.log`, making DB provisioning failures invisible during troubleshooting.
   - **Recommended Fix:** Keep secrets out of logs (as `provision-db-user.js` already does), or write sanitized non-secret failure status codes/events via a trap/wrapper.

---

### Medium-Priority Issues

1. **M-01 — `deploy.sh` First-Deploy `previous-stable-image` Gap (Fixed)**
   - **Location:** `scripts/deploy.sh` (lines 43–48)
   - **Detail:** On the first deployment after Terraform apply, `stable-image` was unset (`None`), so `previous_image` was not written to `previous-stable-image`, causing `scripts/rollback.sh <env>` (without an explicit image URI) to fail.
   - **Fix Applied:** Added an `elif [[ "$previous_image" != "$image_uri" ]]` branch to record `previous_image` into `previous-stable-image` on initial deployment.

2. **M-02 — Graceful Shutdown Keep-Alive Timeout in `server.js` (Fixed)**
   - **Location:** `application/src/server.js` (lines 20–30)
   - **Detail:** `server.close()` waits for idle HTTP keep-alive connections (such as ALB persistent connections) before closing, risking hitting the 10-second `forceExit` timeout and exiting with code `1`.
   - **Fix Applied:** Added `server.closeIdleConnections?.()` after `server.close(...)`.

3. **M-03 — `PUT /api/tasks/:id` Accepted `status: null` and Silently Coerced to `'todo'` (Fixed)**
   - **Location:** `application/src/services/task-service.js` (line 30)
   - **Fix Applied:** Required non-null valid string when `status` is explicitly present on partial updates (`partial ? input.status : (input.status ?? 'todo')`), and added a unit test in `application/tests/unit/tasks.test.js`.

4. **M-04 — `.gitignore` Missing `backend.hcl` and `atlantis/repos.yaml` (Fixed)**
   - **Location:** `.gitignore`
   - **Fix Applied:** Added `backend.hcl`, `!backend.hcl.example`, and `atlantis/repos.yaml`.

5. **M-05 — Missing Launch Template EBS Encryption & RDS `rds.force_ssl` Parameter Group (Open)**
   - **Location:** `infrastructure/modules/compute/main.tf`, `infrastructure/modules/database/main.tf`
   - **Detail:** `aws_launch_template.this` lacks an explicit `block_device_mappings` block with `encrypted = true` (relying on account-level EBS default encryption). `aws_db_instance.this` relies on PostgreSQL 16 engine defaults without an explicit `aws_db_parameter_group` enforcing `rds.force_ssl = 1`.

6. **M-06 — CloudWatch Alarms Monitor `HTTPCode_ELB_5XX_Count` Only, Not `HTTPCode_Target_5XX_Count` (Open)**
   - **Location:** `infrastructure/modules/monitoring/main.tf` (lines 13–27)
   - **Detail:** Application-returned HTTP 500 errors increment `HTTPCode_Target_5XX_Count`, whereas `HTTPCode_ELB_5XX_Count` only captures ALB-generated 502/503/504 errors.

7. **M-07 — RDS CloudWatch Logs Export Creates Unbounded Log Groups Without Retention (Open)**
   - **Location:** `infrastructure/modules/database/main.tf` (line 30)
   - **Detail:** `enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]` auto-creates `/aws/rds/instance/<id>/postgresql` and `/upgrade` log groups with `Never Expire` retention unless pre-created with `retention_in_days` in Terraform.

8. **M-08 — `GET /api/tasks` Has No Pagination / `LIMIT` (Open)**
   - **Location:** `application/src/services/task-service.js` (line 41)
   - **Detail:** Unbounded `SELECT ... FROM tasks` will degrade memory/latency if table rows grow large.

9. **M-09 — `atlantis.yaml` & `terraform-checks.yml` Run `tflint` Without `.tflint.hcl` AWS Plugin (Open)**
   - **Location:** `.github/workflows/terraform-checks.yml`, `atlantis.yaml`
   - **Detail:** Without a `.tflint.hcl` configuring `plugin "aws"`, `tflint --init` installs no cloud-provider ruleset (only built-in Terraform syntax rules run).

---

### Low-Priority Issues

1. **L-01 — Unused Terraform Module Variables (Fixed)**
   - **Location:** `infrastructure/modules/network/variables.tf` (`region`), `infrastructure/modules/monitoring/variables.tf` (`log_retention_days`), `infrastructure/modules/platform/main.tf`
   - **Fix Applied:** Removed unused `region` from `network` and unused `log_retention_days` from `monitoring`. (`compute/variables.tf` `db_user` is passed to `user-data.sh.tftpl` and then overwritten from Secrets Manager; kept for clarity.)

2. **L-02 — Dead Variables in `scripts/deploy-common.sh` (Fixed)**
   - **Location:** `scripts/deploy-common.sh` (lines 49, 81)
   - **Fix Applied:** Removed unused `status` assignment and unused `health_state` local declaration.

3. **L-03 — Documentation Inconsistencies (Fixed)**
   - **Location:** `README.md` (duplicate `tests/` line), `application/README.md` (`postgres_data` -> `postgres-data`), `docs/deployment/runbook.md` (`production` -> `prod` GitHub Environment; `infraopsx-dev` -> `infraopsx/dev/api` and `infraopsx-prod` -> `infraopsx/prod/api`).

4. **L-04 — Minor Code Hygiene Items (Open)**
   - `scripts/deploy-common.sh` line 17 hardcodes `ap-south-1` in `infra_validate_image` regex instead of interpolating `${AWS_REGION}`.
   - `application/src/utils/errors.js` returns `code: 'INTERNAL_ERROR'` for Express body-parser 400 `SyntaxError` / 413 `PayloadTooLargeError` because `error.code` is undefined.
   - `application/Dockerfile` uses mutable tag `node:22-alpine` instead of a pinned digest (`node:22-alpine@sha256:...`).
   - `.github/workflows/*.yml` pin third-party actions by tag (`@v2`, `@v4`, `@v0.33.1`, `@v12`) rather than immutable commit SHAs.
   - `app-ci.yml` requests `security-events: write` without uploading SARIF reports, and writes Jest JSON reports under `docs/test-results/` on the runner instead of `${{ runner.temp }}`.

---

## 3. Domain-by-Domain Audit Summary

### 3.1 Repository Audit
- **Structure:** Clean separation across `application/`, `infrastructure/{bootstrap,modules,environments}`, `.github/workflows/`, `atlantis/`, `scripts/`, `docs/`, `tests/`.
- **Secrets Scan:** Manual inspection and regex scans across `git ls-files` and `git log --all` confirmed **zero real AWS keys, private keys, or production passwords**. Only documented test placeholders exist (`ci-only-dummy-password` in `app-ci.yml`, `unit-test-placeholder` in `application/tests/setup-env.js`, `infraopsx-local-compose-test-only` in `scripts/test-compose.sh`).
- **Dependencies:** `application/package-lock.json` pins `eslint@10.17.0`, `jest@30.2.0`, `express@5.1.0`, `pg@8.16.3`, `zod@4.1.11`, and overrides `glob@14.0.6` and `minimatch@11.0.13`. `npm audit` and `npm audit --omit=dev` both report **0 vulnerabilities**.

### 3.2 Application Audit
- **SQL Injection:** All queries in `task-service.js` use parameterized `$1..$n` bindings; `provision-db-user.js` uses PostgreSQL `format('%I'/'%L', $1, ...)` for DDL.
- **Validation & Error Handling:** Strict UUID regex, unknown-field rejection, body size limit (`32kb`), and sanitized 500 error responses (`errorHandler` logs `error.name` only, never `error.message`).
- **Endpoints:** `/health` (DB-independent liveness), `/ready` (`SELECT 1`, returns `503` on failure without leaking DB errors), `/version` (reports `APP_VERSION` digest and `APP_ENV`).
- **Logging:** Structured JSON via `pino` and `pino-http` with sensitive-path redaction (`authorization`, `cookie`, `password`, `secret`, `databaseUrl`) and `/health` log suppression.
- **Test Coverage (Measured):** `npm run test:unit -- --coverage` on 12 baseline tests reported **85.84% statements, 77.33% branches, 88.46% functions, 92.30% lines** (excluding `src/server.js`; `src/config/database.js` is 0% in unit tests and exercised in integration/Compose tests). After adding the `status: null` unit test, 13/13 unit tests pass; `scripts/test-compose.sh` passed 1/1 PostgreSQL integration test plus full CRUD and outage/recovery checks.

### 3.3 Docker Audit
- **Multi-stage Build:** `dependencies` stage runs `npm ci --omit=dev --ignore-scripts`; `runtime` stage runs as non-root `10001:10001` (`app:app`), exposes `3000`, defines `HEALTHCHECK` on `/health`.
- **Image Size:** Measured `252MB` disk usage (`60.1MB` content size) for `application-app:latest` (base `node:22-alpine` is `232MB`).
- **Secrets & Hardening:** `.dockerignore` excludes `.env`, `.env.*`, `node_modules`, `tests`, `.git`. Compose binds `127.0.0.1` only, uses `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges:true`, `init: true`, `tmpfs` `/tmp`, and persistent volume `postgres-data`.

### 3.4 Terraform & Security Findings
- **Network Isolation:** Public (ALB + NAT), private app (EC2 ASG), and isolated database (RDS, no IGW/NAT route) subnets across 2 AZs (`ap-south-1a`, `ap-south-1b`) with non-overlapping VPC CIDRs (`10.10.0.0/16` dev, `10.20.0.0/16` test, `10.30.0.0/16` prod).
- **Security Groups:** Segmented ALB (`80`/`443` from `alb_ingress_cidrs` -> app `3000`) -> App (`3000` from ALB SG, outbound `0.0.0.0/0`) -> Database (`5432` from App SG only).
- **Encryption & Backups:** RDS uses CMK (`aws_kms_key.database` with rotation), `storage_encrypted = true`, `publicly_accessible = false`, `skip_final_snapshot = false`, `multi_az = true` & `deletion_protection = true` in `prod`. Secrets Manager `application` secret uses the same CMK. Note that `random_password.application` is stored in Terraform state—state access must be strictly restricted.
- **S3 State & Native Locking:** `use_lockfile = true` (supported in Terraform `>= 1.10.0`, tested with `1.16.0`), `encrypt = true`, distinct state keys (`infraopsx/{dev,test,prod}/terraform.tfstate`), S3 versioning, `BucketOwnerEnforced`, Public Access Block, and TLS-only bucket policy.
- **ECR:** `IMMUTABLE` tags, `scan_on_push = true`, `force_delete = false`, lifecycle retention of 20 `sha-` images and 14-day untagged cleanup.
- **IAM Least Privilege & Checkov Gaps:** `security/main.tf` and `platform/main.tf` scope EC2 runtime access to the environment ECR repo, Secrets Manager secrets, KMS key, and image SSM parameter. Remaining host-level risk (master secret read at boot) is already documented in `docs/security/controls.md`. Checkov-flagged omissions (`CKV_AWS_18`, `130`, `136`, `144`, `145`, `158`, `26`, `260`, `354`, `91`, `CKV2_AWS_11`, `12`, `20`, `28`, `61`, `64`) remain open for remediation or documented suppression.

### 3.5 DevSecOps Tooling Verification

| Tool | Local Status | Outcome / Evidence |
|---|---|---|
| `npm audit` / `--omit=dev` | **Available** | **Passed** — `0 vulnerabilities` |
| `terraform` (`v1.16.0`) | **Available** | **Passed** — `fmt -check`, `validate` (all 4 roots), and `static-terraform-plan.sh` (Dev: 58, Test: 58, Prod: 62 adds) |
| `docker` / `docker-compose` | **Available** | **Passed** — `scripts/test-compose.sh` built image, ran CRUD, DB/API outage recovery, and integration test |
| `gitleaks` | **Not installed** | **Not run locally** — CI-configured only. Validated dummy-credential regex detection (`AKIA...` in `/tmp`, immediately deleted). |
| `trivy` | **Not installed** | **Not run locally** — CI-configured only. |
| `checkov` | **Not installed** | **Not run locally** — CI/Atlantis-configured only (`soft_fail: false`); expected failures documented above. |
| `tflint` | **Not installed** | **Not run locally** — CI/Atlantis-configured only; unused module variables fixed proactively. |

---

## 4. GitHub Readiness & Safe Branch Migration Strategy

- **Observed State (Unmodified):**
  - `git remote -v`: `origin https://github.com/conqquest/infraopsx.git`
  - `git branch -vv`: `* main 4904e85 [origin/master]`
  - `.git/config`: `[branch "main"] remote = origin; merge = refs/heads/master`
- **Risk:** Plain `git push` updates `origin/master`, bypassing all workflows (`branches: [main]`) and Atlantis (`branch: /main/`).
- **Safe Migration Plan (Requires Owner Execution):**
  1. Push local `main` to `origin/main` and switch tracking:
     ```bash
     git push -u origin main:main
     ```
  2. In GitHub (`conqquest/infraopsx` → Settings → Branches), set **`main`** as the default branch.
  3. Enable branch protection / rulesets on `main`: require PRs, require `Application CI` and `Terraform checks`, block force pushes.
  4. Configure GitHub Environments (`dev`, `test`, `prod`), setting `AWS_ACCOUNT_ID` and `AWS_ROLE_ARN` variables per environment and requiring manual reviewer approval on `prod`.
  5. Delete the obsolete remote `master` branch once `main` is verified:
     ```bash
     git push origin --delete master
     git fetch --prune
     ```

---

## 5. AWS Cost Review & Cheapest Safe Dev Demonstration Model

### Audit of Existing Cost Model (`docs/cost/estimate.md`)
`docs/cost/estimate.md` estimates **USD 370–410+/month** for all three environments continuously active (`ap-south-1`). While core hourly figures (4 NAT Gateways ≈ \$164/mo, 3 ALBs ≈ \$49–53/mo, EC2 ≈ \$46–49/mo, RDS ≈ \$92/mo) are reasonable order-of-magnitude Mumbai estimates, the model omits or understates several real charges produced by the Terraform code:
1. **Public IPv4 Address Charges (~\$36.50/mo across 3 envs):** 2 public IPs per ALB (2 AZs) + 1 EIP per NAT Gateway = 10 public IPv4s × \$0.005/hr × 730 hr.
2. **EC2 Detailed Monitoring (~\$8.40/mo across 4 instances):** `compute/main.tf` sets `monitoring { enabled = true }` (1-minute metrics), even though CloudWatch alarms use `period = 300` (which free basic 5-minute monitoring supports).
3. **KMS & Secrets Manager (~\$5.40/mo):** 3 CMKs (\$3/mo) + 6 Secrets Manager secrets (\$2.40/mo).
4. **EBS gp3 Root Volumes (~\$11/mo):** ~30 GB gp3 per AL2023 EC2 instance (4 × 30 GB = 120 GB).
5. **RDS CloudWatch Logs Export:** `postgresql` and `upgrade` logs exported without retention expiry incur ongoing ingestion and storage charges.
6. **NAT Data Processing & Inter-AZ Transfer:** \$0.056/GB NAT processing plus \$0.02/GB cross-AZ traffic when AZ-b app instances use the AZ-a NAT Gateway or communicate across AZs with RDS.

### Recommended Cheapest Safe Dev Demonstration Configuration
To demonstrate InfraOpsX safely in AWS without incurring \$100–400/month in idle spend:
1. **Deploy ONLY `bootstrap` + `dev`:** Leave `test` and `prod` unapplied.
2. **Time-box the Dev stack:** Apply Dev right before the demo and run `terraform destroy` immediately after (a 6-hour Dev demo window with 1 NAT Gateway, 1 ALB, 1 `t3.micro`, and 1 `db.t4g.micro` costs **under USD 2–5** total, including S3/ECR/KMS minimums).
3. **Disable EC2 Detailed Monitoring in Dev:** Change `monitoring { enabled = false }` (or make it variable-driven `var.environment == "prod"`) to save ~\$2.10/month with no loss of 5-minute alarm fidelity.
4. **Keep 1 NAT Gateway rather than VPC Endpoints:** Replacing 1 NAT Gateway (~\$41/mo) with 5 Interface VPC Endpoints (ECR API/DKR, S3 Gateway, Secrets Manager, SSM, CloudWatch Logs across 2 AZs) costs ~\$73/mo—**more expensive** than 1 NAT Gateway. Keep `nat_gateway_count = 1` for Dev.
5. **Disposable Demo RDS Hygiene:** Set `skip_final_snapshot = true` (or clean up final snapshots after `destroy`) and remove `enabled_cloudwatch_logs_exports` in Dev (or manage `/aws/rds/...` log group retention) so no orphaned snapshots/logs continue billing after teardown. Note that KMS keys enforce a minimum 7-day deletion waiting period and Secrets Manager secrets enforce a 7-day recovery window (`recovery_window_in_days = 7`).

---

## 6. Fixes Applied During This Audit

All changes below were verified locally with `npm run lint`, `eslint scripts/*.js`, `npm run test:unit` (13/13 passed), `npm audit` (0 advisories), `terraform fmt -check`, `terraform validate` (all 4 roots), `static-terraform-plan.sh` (`dev`/`test`/`prod`), `bash -n`, YAML parsing, and `scripts/test-compose.sh` (Compose build, CRUD, outage recovery, and integration test passed):

1. `infrastructure/modules/compute/templates/user-data.sh.tftpl` & `application/scripts/migrate.js`: Added Amazon RDS global CA bundle download/mount + `NODE_EXTRA_CA_CERTS` for TLS verification, and aligned `migrate.js` SSL config.
2. `infrastructure/bootstrap/main.tf`: Fixed `ec2:CreateLaunchTemplateVersion` `Project` tag condition (`["infraopsx", "InfraOpsX"]`) and added scoped `iam:PassRole` for EC2 instance roles.
3. `.github/workflows/terraform-checks.yml` & `scripts/static-terraform-plan.sh`: Fixed `${{ runner.temp }}` plan path mismatch and added temp directory cleanup trap.
4. `.github/workflows/app-cd.yml`: Restricted `workflow_run` CD trigger to `push` events from the same repository and validated resolved ECR digest format.
5. `scripts/deploy.sh` & `scripts/deploy-common.sh`: Recorded `previous-stable-image` on initial deployment and removed dead variables (`status`, `health_state`).
6. `application/src/server.js`, `application/src/services/task-service.js`, `application/tests/unit/tasks.test.js`: Added `server.closeIdleConnections?.()` on shutdown, rejected `status: null` on `PUT`, and added unit test coverage.
7. `infrastructure/modules/{network,monitoring}/variables.tf` & `infrastructure/modules/platform/main.tf`: Removed unused `region` and `log_retention_days` variables.
8. `.gitignore`, `README.md`, `application/README.md`, `docs/deployment/runbook.md`: Ignored `backend.hcl` and `atlantis/repos.yaml`; corrected `prod` Environment name, ECR repository URI examples, Compose volume name, and duplicate directory line.

---

## 7. Phase N2: Critical Blocker Remediation & Verification

All four Phase N2 architectural blockers were implemented and locally verified without provisioning AWS resources or committing/pushing changes.

### 7.1 Blocker 1 — Two-Stage ECR/ASG Provisioning (Circular Dependency Resolved)
- **Stage 1 (`app_image_uri = null`):** `infrastructure/environments/{dev,test,prod}` default `app_image_uri = null`. In `infrastructure/modules/compute/main.tf`, `aws_autoscaling_group.this` sets `min_size = 0` and `desired_capacity = 0` when `app_image_uri == null`, while storing `TargetMinSize` and `TargetDesiredCapacity` tags and ignoring post-Stage-1 drift via `lifecycle { ignore_changes = [desired_capacity, min_size, launch_template] }`. Terraform provisions VPC, VPC Flow Logs, security groups, KMS, RDS, Secrets Manager, ECR, ALB, Launch Template, and CloudWatch/SNS without requiring a pre-existing ECR image.
- **Stage 2 (`scripts/deploy.sh` / `app-cd.yml`):** Builds and scans the image, pushes `sha-<commit>` to ECR, resolves its exact `@sha256:...` digest, embeds that digest into a new Launch Template version, scales the ASG from `0` to `TargetMinSize`/`TargetDesiredCapacity`, and verifies ALB targets, `/ready`, and `/version`.
- **Stage 1 Static Plans Verified:** Dev (`71 to add`), Test (`71 to add`), Prod (`75 to add`).

### 7.2 Blocker 2 — Immutable Launch Template Rollout & Rollback Redesign
- **Eliminated Mutable Runtime Pointer:** Removed `aws_ssm_parameter.app_image` and EC2 `ssm:GetParameter` permissions from `infrastructure/modules/platform/main.tf` and `user-data.sh.tftpl`. Each Launch Template version now embeds `IMAGE_URI='<ecr-repo@sha256:...>'` directly inside its `UserData`.
- **Zero-Downtime Rolling Refresh & Safe Rollback:** `deploy-common.sh` sets `MinHealthyPercentage=100, MaxHealthyPercentage=200` when `max_size >= desired * 2` (`AutoRollback=true`). Because previous Launch Template versions carry their own immutable `UserData`, AWS `AutoRollback` cannot accidentally pull a broken image digest.
- **Bash `errexit` Safeguard:** Fixed `set -e` suppression inside `if ! infra_deploy_lt_version ...` by enforcing explicit `|| return 1` checks throughout `scripts/deploy-common.sh`.
- **Deployment Tracking & History:** SSM parameters (`/infraopsx/<env>/stable-lt-version`, `previous-stable-lt-version`, `stable-image`, `previous-stable-image`, and bounded 10-entry `deployment-history`) are managed solely by `deploy.sh`/`rollback.sh` and scoped in `infrastructure/bootstrap/main.tf`. Rollback modifies only Launch Template/ASG state and never touches RDS or networking.
- **Mocked Verification (`tests/integration/test-deploy-rollback.sh`):** All 7 mocked AWS CLI + `curl` scenarios passed (Stage 1→2 scale-up, Stage 1→2 failure scale-back to `0`, rolling LT version bump, failed rolling deploy rollback to immutable previous LT, manual `rollback.sh`, Prod missing-domain block, and Prod strict HTTPS validation).

### 7.3 Blocker 3 — Checkov Security Remediation & Justified Exceptions
Executed `bridgecrew/checkov:latest` (`-d /tf --framework terraform`) in an isolated container:
- **Baseline (pre-N2):** `Passed checks: 162, Failed checks: 31, Skipped checks: 0`
- **Post-N2:** **`Passed checks: 222, Failed checks: 0, Skipped checks: 45`**

**Genuine Security Remediations Implemented:**
- `infrastructure/bootstrap/main.tf`: Added CMK (`aws_kms_key.state` with key rotation and explicit policy) + `aws_s3_bucket_server_side_encryption_configuration` (`aws:kms`), S3 server access logging (`aws_s3_bucket.state_logs` + `aws_s3_bucket_logging.state`), S3 versioning on `state_logs`, and lifecycle expiration rules (`CKV_AWS_18`, `21`, `145`, `CKV2_AWS_61`, `64`).
- `infrastructure/modules/network/main.tf`: Removed `map_public_ip_on_launch = true` on public subnets (`CKV_AWS_130`), locked down `aws_default_security_group` (`CKV2_AWS_12`), and enabled VPC Flow Logs (`REJECT` traffic to KMS-encrypted CloudWatch log group, `CKV2_AWS_11`).
- `infrastructure/modules/platform/main.tf`: Added explicit KMS key policy (`CKV2_AWS_64`), KMS encryption on CloudWatch Log Groups (`CKV_AWS_158`) and ECR (`CKV_AWS_136`), and removed unencrypted `aws_ssm_parameter.app_image` (`CKV2_AWS_34`).
- `infrastructure/modules/monitoring/main.tf`: Added KMS encryption on SNS topic (`CKV_AWS_26`) and added `HTTPCode_Target_5XX_Count` alarm.
- `infrastructure/modules/database/main.tf`: Added `aws_db_parameter_group` (`rds.force_ssl = 1`, `log_statement = "ddl"`, `log_min_duration_statement = "1000"`, `CKV2_AWS_30`) and KMS key on Prod Performance Insights (`CKV_AWS_354`).
- `infrastructure/modules/compute/main.tf`: Added KMS-encrypted EBS `block_device_mappings` on Launch Template, and S3 ALB access-logs bucket with versioning, lifecycle expiry, TLS-only + ELB delivery policy (`CKV_AWS_91`, `CKV_AWS_21`).

**Scoped, Justified Checkov Exceptions (`45` resource-level instances across shared modules/roots):**

| Check ID | Resource(s) | Reason & Cost/Architecture Justification | Residual Risk |
|---|---|---|---|
| `CKV_AWS_18`, `144`, `145`, `CKV2_AWS_62` | `state_logs`, `alb_logs` S3 buckets | Access-log destination buckets cannot log to themselves; AWS ALB log delivery requires `AES256` (SSE-KMS unsupported); single-region demo does not justify cross-region replication or event notifications. | Low; protected by `BucketOwnerEnforced`, Public Access Block, TLS-only policy, and 14–30d lifecycle expiry. |
| `CKV_AWS_144`, `CKV2_AWS_62` | `bootstrap` `state` S3 bucket | Single-region `ap-south-1` academic state; cross-region replication doubles state storage/transfer cost without multi-region DR requirement. | Low; S3 versioning, KMS CMK, and S3 access logging protect state integrity. |
| `CKV2_AWS_5` | `security` SGs (`alb`, `app`, `database`) | Cross-module attachment (`compute` ALB/LT and `database` RDS) causes a static module-graph false positive in Checkov. | None; all three SGs are attached. |
| `CKV2_AWS_28` | `compute` `aws_lb.this` | AWS WAFv2 adds ~USD 18+/month across environments for a stateless academic demo API. | Moderate for public exposure; mitigated by `drop_invalid_header_fields`, `alb_ingress_cidrs`, Helmet, `32kb` limit, and strict Zod validation. |
| `CKV_AWS_2`, `103`, `260`, `CKV2_AWS_20`, `CKV_AWS_150` | `compute` ALB / HTTP listener, `security` `alb_http` | Dev/Test support short-lived HTTP demos (`certificate_arn = null`) and easy teardown; Prod enforces HTTPS redirect, `ELBSecurityPolicy-TLS13-1-2-2021-06`, and ALB deletion protection. | Plaintext HTTP in Dev/Test only if public; restrict `alb_ingress_cidrs` in `tfvars` for demos. |
| `CKV_AWS_378` | `compute` `aws_lb_target_group.this` | TLS terminates at ALB; ALB-to-EC2 traffic stays on private subnets restricted to ALB SG port 3000. | Low within private VPC SG boundary. |
| `CKV_AWS_157`, `293`, `118`, `161`, `CKV2_AWS_57` | `database` `aws_db_instance.this`, `aws_secretsmanager_secret.application` | Multi-AZ & deletion protection enabled in `prod`, disabled in `dev`/`test` for cost and demo teardown; Enhanced Monitoring & rotation Lambda deferred for cost/complexity; uses 40-char CSPRNG password + `rds.force_ssl=1`. | Dev/Test DB is single-AZ; manual secret rotation required until Lambda rotation is added. |
| `CKV_AWS_338` | `application` and `vpc_flow_logs` log groups | 7/14/30-day retention prevents unbounded demo CloudWatch storage charges. | Logs age out after configured retention window. |

### 7.4 Blocker 4 — Production HTTPS Validation (Strict TLS Hostname Verification)
- Added `app_domain` variable across `compute`, `platform`, and `environments/{dev,test,prod}`, with strict hostname validation alongside `alb_certificate_arn` in `infrastructure/environments/prod/variables.tf` and `app_domain` in `prod/terraform.tfvars.example`.
- Wired `APP_DOMAIN` (`PROD_APP_DOMAIN`, `DEV_APP_DOMAIN`, `TEST_APP_DOMAIN`) in `.github/workflows/app-cd.yml`.
- Updated `scripts/deploy-common.sh` (`infra_validate_prod_domain`, `infra_resolve_api_url`): Prod deployments **fail closed** (`exit 2`) before mutating AWS state if `APP_DOMAIN` is missing/invalid, and **never** use `curl -k` / `--insecure` or fall back to `https://<alb-dns>`.

### 7.5 Updated Dev Deployment Readiness
- **Codebase & CI/IaC Readiness:** All technical blockers (**BLK-01** through **BLK-05**) are resolved and locally verified (`lint`, 13 unit tests, `npm audit`, Checkov 222/0/45, Terraform `fmt`/`validate`/Stage 1 static plans, and 7 mocked deploy/rollback tests).
- **Remaining Operational Prerequisites (External to Repository):** **BLK-06** (owner must push `main:main` to `origin` and set `main` as default/protected branch) and **BLK-07** (apply `bootstrap`, configure GitHub Environments `dev`/`test`/`prod`, set `AWS_ACCOUNT_ID`, `AWS_ROLE_ARN`, and `PROD_APP_DOMAIN`, then run Stage 1 Dev `terraform apply` with `app_image_uri = null` followed by Stage 2 `app-cd.yml`). Once those owner/account prerequisites are completed, **Dev is ready for its first Stage 1 → Stage 2 deployment**.
