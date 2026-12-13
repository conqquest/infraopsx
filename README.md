# InfraOpsX User Manual

Practical instructions to install, configure, validate, bootstrap, deploy, verify, roll back, and clean up InfraOpsX.

> **Verification status:** Local CLI tests, application unit tests, Docker Compose integration tests, security scanners, and Terraform static plans have run locally. Live AWS provisioning (`bootstrap`, `dev`, `test`, `prod`), live ALB/RDS checks, and hosted GitHub Actions deployments remain **unverified** until executed against an unrestricted AWS account.

---

## 1. Prerequisites

Install these tools before running InfraOpsX:

- **Git** (`>= 2.40`): [git-scm.com/downloads](https://git-scm.com/downloads)
- **Python 3** (`>= 3.10`, standard library only; PyYAML is optional): [python.org/downloads](https://www.python.org/downloads/)
- **Terraform** (`>= 1.10.0`, required for `use_lockfile = true` S3 native locking): [developer.hashicorp.com/terraform/install](https://developer.hashicorp.com/terraform/install)
- **AWS CLI v2** (required for SSO and ECR login): [AWS CLI v2 install guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
- **Docker & Docker Compose** (running daemon required for Stage 2 image builds): [docs.docker.com/get-docker](https://docs.docker.com/get-docker/)
- **jq** (`>= 1.6`, required by `scripts/deploy.sh` and `scripts/rollback.sh`): [jqlang.github.io/jq/download](https://jqlang.github.io/jq/download/)
- **Node.js 22** (required only for local API linting/tests under `application/`): [nodejs.org](https://nodejs.org/)
- **AWS account** without an Organization SCP blocking S3, KMS, IAM, SSM, EC2, ECR, RDS, ELBv2, Secrets Manager, or CloudWatch, using an IAM user or role allowed to provision those services.
- **GitHub repository** (required only if using GitHub Actions CI/CD or optional Atlantis).

OS install commands:

```bash
# Ubuntu / Debian / Windows WSL2 (Ubuntu)
sudo apt-get update && sudo apt-get install -y git python3 jq curl unzip

# Arch Linux
sudo pacman -S git python jq docker docker-compose terraform

# Fedora
sudo dnf install -y git python3 jq docker-cli docker-compose

# macOS (Homebrew)
brew install git python terraform awscli jq node@22
```

For Terraform, Docker Engine/Desktop, and AWS CLI v2 bundle installers where distro packages are outdated, follow the official vendor links above. On Windows, run all commands inside **WSL2 (Ubuntu)** with Docker Desktop WSL2 integration enabled.

---

## 2. Installation

```bash
git clone https://github.com/conqquest/infraopsx.git
cd infraopsx
chmod +x infraopsx
./infraopsx setup
```

- `git clone ...`: Clones the repository locally. Replace the URL if working from your own fork.
- `cd infraopsx`: Enters the repository root where all `./infraopsx` commands run.
- `chmod +x infraopsx`: Ensures the CLI entry script is executable on Linux, macOS, and WSL2.
- `./infraopsx setup`: Detects your OS (`arch`, `debian`, `fedora`, `macos`, or `wsl2`), checks installed tool versions without modifying your system, and prints OS-specific commands for anything missing or outdated.

*(Optional global command: `pipx install ./cli` installs `infraopsx` onto `PATH`.)*

---

## 3. AWS Authentication

Configure AWS credentials locally before running `./infraopsx configure` or `./infraopsx validate`. Never store AWS access keys in `infraopsx.yaml`, Terraform files, or Git.

**Option A — AWS CLI profile:**

```bash
aws configure --profile my-dev
aws sts get-caller-identity --profile my-dev
```

Configures `~/.aws/credentials` and `~/.aws/config` for a named profile and confirms the active account ID.

**Option B — AWS SSO profile (recommended for IAM Identity Center):**

```bash
aws configure sso --profile my-sso
aws sso login --profile my-sso
aws sts get-caller-identity --profile my-sso
```

Authenticates through your SSO portal and verifies short-lived session credentials. Re-run `aws sso login --profile my-sso` whenever tokens expire.

**Option C — Environment credentials:**

```bash
export AWS_ACCESS_KEY_ID="..."
export AWS_SECRET_ACCESS_KEY="..."
export AWS_SESSION_TOKEN="..."   # include when using temporary STS credentials
export AWS_REGION="ap-south-1"
aws sts get-caller-identity
```

Provides credentials through shell environment variables; select `env` as the auth method in `./infraopsx configure`.

**Option D — IAM role (EC2 instance profile, ECS task role, or assumed role):**

```bash
aws sts get-caller-identity
```

Uses AWS instance metadata or an already configured `role_arn` AWS CLI profile; select `iam_role` (or `profile`) in `./infraopsx configure`.

---

## 4. Project Configuration

```bash
./infraopsx configure
```

Runs the interactive wizard that writes `infraopsx.yaml` and environment Terraform files with `0600` permissions (all gitignored). If `infraopsx.yaml` already exists, its values are offered as defaults.

Wizard prompts in order:

1. **AWS region**: Target AWS region (default `ap-south-1`).
2. **AWS authentication method**: One of `profile`, `sso`, `env`, or `iam_role`.
3. **AWS CLI profile name** *(only for `profile` or `sso`)*: Profile from `~/.aws/config`.
4. **12-digit AWS account ID**: Verified against live `sts get-caller-identity` output when reachable.
5. **Terraform remote state S3 bucket name**: Globally unique lowercase S3 bucket name (3–58 characters, e.g. `infraopsx-tf-state-<account>-<region>`).
6. **GitHub username or organization**: Owner slug used in IAM OIDC trust conditions (`repo:<owner>/<repo>:...`).
7. **GitHub repository name**: Repository name (default `infraopsx`).
8. **Amazon Linux 2023 AMI ID**: Auto-resolved from `/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64` when STS/SSM is reachable; can be filled later for offline validation.
9. **Reuse existing GitHub OIDC provider?** *(shown only if IAM already contains `token.actions.githubusercontent.com`)*: Select `y` to reference the existing provider ARN instead of creating a duplicate.
10. **Per environment (`dev`, `test`, `prod`)**:
    - Enable environment (`y/n`)
    - Allowed ALB ingress CIDRs (comma-separated, e.g. `YOUR_IP/32` or `0.0.0.0/0`)
    - Optional SNS alarm email
    - Custom domain and ACM certificate ARN (optional for `dev`/`test`; **mandatory** for `prod`)
11. **Enable Atlantis PR Terraform workflow guidance?**: `y` or `N` (default `false`).
12. **Enable CloudWatch dashboard, alarms, and SNS?**: `Y` or `n` (default `true`).

Example [infraopsx.yaml.example](infraopsx.yaml.example) layout generated as `infraopsx.yaml`:

```yaml
project:
  name: infraopsx
  region: ap-south-1
  ami_id: ami-0123456789abcdef0

aws:
  auth_method: profile
  profile: my-dev
  account_id: "111122223333"
  state_bucket: infraopsx-tf-state-111122223333-ap-south-1

github:
  owner: your-github-username
  repository: infraopsx
  default_branch: main

environments:
  dev:
    enabled: true
    alb_ingress_cidrs:
      - 203.0.113.10/32
    alarm_email: null
    domain: null
    certificate_arn: null
  test:
    enabled: false
    alb_ingress_cidrs:
      - 0.0.0.0/0
    alarm_email: null
    domain: null
    certificate_arn: null
  prod:
    enabled: false
    alb_ingress_cidrs:
      - 0.0.0.0/0
    alarm_email: ops@example.com
    domain: api.example.com
    certificate_arn: arn:aws:acm:ap-south-1:111122223333:certificate/11111111-2222-3333-4444-555555555555

deployment:
  enable_atlantis: false
  enable_monitoring: true
  create_github_oidc_provider: true
  existing_github_oidc_provider_arn: null
```

Generated gitignored files:
- `infraopsx.yaml`
- `infrastructure/bootstrap/bootstrap.tfvars`
- `infrastructure/environments/<env>/terraform.tfvars` (only for enabled environments)
- `infrastructure/environments/<env>/backend.hcl` (only for enabled environments)

To change settings later, re-run `./infraopsx configure` or edit `infraopsx.yaml` directly and run `./infraopsx validate` to regenerate Terraform files. See [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

---

## 5. Validate Configuration

```bash
./infraopsx validate
./infraopsx doctor
```

- `./infraopsx validate`: Checks `infraopsx.yaml` schema, blocks forbidden secret keys, runs `terraform fmt -check -recursive infrastructure`, validates initialized Terraform roots, verifies AWS STS account match, and probes SSM AL2023 AMI access. Pass `--offline` (`./infraopsx validate --offline`) to skip AWS STS/SSM checks.
- `./infraopsx doctor`: Audits OS tools, Docker daemon reachability, Git branch tracking (`main` vs `origin/master`), `infraopsx.yaml` validity, AWS STS identity, and AWS Organizations SCP restrictions.

Expected result: `[OK]` lines ending with `Configuration, formatting, and AWS checks passed.` and `All diagnostic checks passed.` Common failures (`missing_credentials`, `sso_expired`, `scp_denied`, unconfigured `infraopsx.yaml`) print specific remediation commands.

---

## 6. AWS Bootstrap

```bash
./infraopsx plan bootstrap
./infraopsx bootstrap
```

- `./infraopsx plan bootstrap`: Pre-checks S3 bucket safety and existing GitHub OIDC providers, runs `terraform init` and `terraform plan` in `infrastructure/bootstrap`, and displays resources to create without applying changes.
- `./infraopsx bootstrap`: Shows the bootstrap plan, prints estimated cost, and prompts `Apply this bootstrap plan in AWS? [y/N]` before provisioning. Use `./infraopsx bootstrap --plan-only` to generate a plan only or `--yes` to skip the apply prompt.

Resources created:
- Versioned, CMK-encrypted S3 remote state bucket (`<aws.state_bucket>`) and S3 access-logging bucket (`<aws.state_bucket>-logs`)
- KMS customer-managed key with alias `alias/infraopsx-tf-state`
- GitHub OIDC identity provider (unless `create_github_oidc_provider: false`)
- Environment IAM deploy roles (`infraopsx-github-dev-deploy`, `infraopsx-github-test-deploy`, `infraopsx-github-prod-deploy`)

Required permissions: S3 (`CreateBucket`, `PutBucketPolicy`, encryption/versioning/logging/lifecycle), KMS (`CreateKey`, `CreateAlias`, `PutKeyPolicy`), and IAM (`CreateOpenIDConnectProvider`, `CreateRole`, `PutRolePolicy`).

Estimated cost: **~USD 1.05/month** (1 KMS CMK plus minimal S3 storage).

Existing resources:
- If `<aws.state_bucket>` belongs to another account or lacks the `Project=InfraOpsX` tag, bootstrap refuses to overwrite its policy—choose a unique `aws.state_bucket`.
- If an OIDC provider already exists in the account, set `deployment.create_github_oidc_provider: false` and `deployment.existing_github_oidc_provider_arn` (via `./infraopsx configure`). See [docs/BOOTSTRAP.md](docs/BOOTSTRAP.md).

---

## 7. Deploy Environments

Always generate and inspect the plan before deploying:

```bash
./infraopsx plan dev
./infraopsx deploy dev

./infraopsx plan test
./infraopsx deploy test

./infraopsx plan prod
./infraopsx deploy prod
```

- `./infraopsx plan <env>`: Runs `terraform init` with `<env>/backend.hcl` and saves a binary plan to `infrastructure/environments/<env>/<env>.tfplan`. Pass `--static` (`./infraopsx plan dev --static`) for an offline backend-free dry run using placeholder credentials.
- `./infraopsx deploy <env>`: Runs the **two-stage ECR/ASG process**:
  1. **Stage 1 (Infrastructure):** Applies VPC, public/private/isolated subnets, NAT Gateway(s), security groups, ALB, target group, IAM roles, KMS-encrypted Secrets Manager & RDS PostgreSQL, ECR repository (`infraopsx/<env>/api`), CloudWatch/SNS (if enabled), and an ASG at `0` capacity when `app_image_uri` is unset. Prompts `Approve and apply Stage 1 Terraform plan for '<env>'? [y/N]`.
  2. **Stage 2 (Application rollout):** Prompts to build the Docker image from `./application`, scan with local `trivy` if installed, log in and push `:sha-<commit>` to ECR, resolve the immutable `@sha256:...` digest, and invoke `scripts/deploy.sh <env> <image-uri>` (creates a new Launch Template version, triggers an ASG Instance Refresh, and validates target + HTTP health). Pass `--infra-only` (`./infraopsx deploy dev --infra-only`) to stop after Stage 1.

Production safeguard: `./infraopsx deploy prod` aborts if `environments.prod.domain` or `environments.prod.certificate_arn` is missing, and requires you to type `DEPLOY infraopsx-prod` exactly before planning begins.

Estimated continuous costs (`ap-south-1`):
- `dev` / `test`: ~USD 70–85/month (1 NAT Gateway, 1 ALB, `t3.micro`, `db.t4g.micro`; ~USD 1–3 for a short 6-hour demo).
- `prod`: ~USD 230–280+/month (2 NAT Gateways, 1 ALB, 2 `t3.small`, Multi-AZ `db.t4g.small`, HTTPS ACM). See [docs/cost/estimate.md](docs/cost/estimate.md).

---

## 8. Application Access and Verification

Retrieve Terraform outputs for your deployed environment (example `dev`):

```bash
terraform -chdir=infrastructure/environments/dev output -raw api_url
terraform -chdir=infrastructure/environments/dev output -raw application_log_group_name
```

- `api_url`: Returns the HTTP (`dev`/`test`) or HTTPS (`prod` or custom domain) endpoint URL.
- `application_log_group_name`: Returns the CloudWatch log group containing EC2 bootstrap and container logs.

Set `APP_URL` to the ALB output (or your HTTPS custom domain for `prod`) and verify health, readiness, version, and tasks:

```bash
export APP_URL="$(terraform -chdir=infrastructure/environments/dev output -raw api_url)"

curl -fsS "$APP_URL/health"
curl -fsS "$APP_URL/ready"
curl -fsS "$APP_URL/version"

curl -fsS -X POST "$APP_URL/api/tasks" \
  -H 'content-type: application/json' \
  -d '{"title":"Verify deployment"}'
curl -fsS "$APP_URL/api/tasks"
```

- `/health`: Returns HTTP `200` liveness status without querying PostgreSQL.
- `/ready`: Executes a live PostgreSQL query via RDS TLS; HTTP `200` confirms database connectivity without exposing credentials (`503` if PostgreSQL is unreachable).
- `/version`: Returns service name, configured `APP_VERSION`, and deployment environment.
- `/api/tasks`: Creates and lists persisted tasks (`GET /api/tasks`, `POST /api/tasks`, `GET /api/tasks/:id`, `PUT /api/tasks/:id`, `DELETE /api/tasks/:id`). See [docs/deployment/api.md](docs/deployment/api.md).

View recent application container logs in CloudWatch:

```bash
LOG_GROUP="$(terraform -chdir=infrastructure/environments/dev output -raw application_log_group_name)"
aws logs tail "$LOG_GROUP" --since 15m --region ap-south-1
```

Tails recent CloudWatch log events emitted by the EC2 host and Docker container in the target region.

---

## 9. Status and Rollback

```bash
./infraopsx status
./infraopsx rollback dev
./infraopsx rollback test
./infraopsx rollback prod
```

- `./infraopsx status`: Displays current Git branch/upstream, `infraopsx.yaml` account/region settings, live STS identity, state bucket status, and a summary table of ECR, ASG, ALB, and RDS states for each enabled environment.
- `./infraopsx rollback <env> [target]`: Rolls back using `scripts/rollback.sh`. With no `[target]`, restores the previously recorded stable Launch Template version from SSM (`/infraopsx/<env>/previous-stable-lt-version`). Optionally pass a numeric Launch Template version (`./infraopsx rollback dev 3`) or a full ECR `@sha256:...` URI from the same environment. `prod` rollback requires typing `ROLLBACK infraopsx-prod`.

What rollback changes vs. what it leaves untouched:
- **Changes:** Updates the ASG Launch Template version, runs an ASG Instance Refresh (falling back to terminating instances in rolling fashion if desired/min constraints require it), validates ALB target health and `/health` + `/ready`, and updates stable/previous SSM rollback pointers.
- **Does NOT change:** VPC, subnets, NAT Gateways, security groups, ALB, RDS PostgreSQL data/schema, KMS keys, Secrets Manager secrets, S3 state, or existing immutable ECR images. See [docs/deployment/runbook.md](docs/deployment/runbook.md).

---

## 10. GitHub Actions and Atlantis (Optional)

### GitHub Actions CI/CD (OIDC)

Workflows in `.github/workflows/`:
- `app-ci.yml`: Runs on pushes and pull requests to `main`; executes API lint/unit tests, `npm audit`, Gitleaks, Docker build, Trivy scan, and Compose + PostgreSQL integration tests.
- `terraform-checks.yml`: Runs on Terraform/workflow changes on `main`; runs `terraform fmt`, `validate`, static plans, Checkov, and TFLint.
- `app-cd.yml`: Triggers after `Application CI` succeeds on `main`; authenticates via OIDC (no static AWS keys), builds/scans/pushes to ECR with `@sha256` digest, and runs `scripts/deploy.sh` for `dev`, then `test`, then `prod`.

Setup steps:
1. Ensure your default remote branch is `main` (`git push -u origin main`).
2. Create three GitHub Environments in repository **Settings → Environments**: `dev`, `test`, and `prod`.
3. Under `prod` **Deployment protection rules**, enable **Required reviewers** (the workflow's `deploy-prod` step requires manual Environment approval and passes `PRODUCTION_DEPLOYMENT_APPROVED=true`).
4. In each GitHub Environment (`dev`, `test`, `prod`), set **Environment Variables** using the role ARNs printed by `./infraopsx bootstrap`:
   - `AWS_ACCOUNT_ID`: Your 12-digit AWS account ID
   - `AWS_ROLE_ARN`: Matching `arn:aws:iam::<account>:role/infraopsx-github-<env>-deploy`
   - `AWS_REGION`: AWS region (default `ap-south-1` if omitted)
   - `DEV_APP_DOMAIN`, `TEST_APP_DOMAIN`, or `PROD_APP_DOMAIN` (mandatory in `prod` so TLS hostname verification passes)
5. *(Optional)* Add repository secret `INFRACOST_API_KEY` if you enable Infracost in PR checks. Never add `AWS_ACCESS_KEY_ID` or `AWS_SECRET_ACCESS_KEY` to GitHub Secrets.

### Atlantis (Optional)

Atlantis is disabled by default (`enable_atlantis: false`) and is **not required** when using `./infraopsx` and GitHub Actions. If you run a self-hosted Atlantis server:

1. Point GitHub repository webhooks (`pull_request` and `issue_comment` events) to your TLS-terminated Atlantis server using an HMAC webhook secret.
2. Copy [atlantis/repos.yaml.example](atlantis/repos.yaml.example) to your server configuration and set `TF_STATE_BUCKET` plus non-secret `TF_VAR_*` runtime variables on the Atlantis runner.
3. Configure [atlantis.yaml](atlantis.yaml) branch filters (`main`) and run `/atlantis plan -p dev` / `/atlantis apply -p dev` from pull requests.

Full setup instructions: [atlantis/README.md](atlantis/README.md).

---

## 11. Cleanup

```bash
./infraopsx destroy dev
./infraopsx destroy test
./infraopsx destroy prod
```

- `./infraopsx destroy dev` / `test`: Generates and shows a destroy plan and asks for `[y/N]` confirmation twice before running `terraform destroy`.
- `./infraopsx destroy prod`: Requires typing `DESTROY infraopsx-prod`, generates a destroy plan, and asks for `[y/N]` confirmation before applying. Note that `prod` sets RDS `deletion_protection = true` and ALB `enable_deletion_protection = true` by default in Terraform; disable them explicitly before destroying `prod`.

Retained resources and ongoing cost warnings:
- **Terraform state (`bootstrap`):** `destroy` deletes only the target environment, leaving the S3 state bucket, state logs bucket, KMS key (~USD 1/month), and GitHub OIDC roles intact so state remains recoverable.
- **RDS final snapshots:** Production sets `skip_final_snapshot = false`, retaining a final RDS snapshot in AWS that incurs storage charges until deleted manually in the RDS console/CLI.
- **ECR repositories & CloudWatch logs:** Environment ECR repositories use `force_delete` only if configured/empty; check ECR images, EBS/RDS snapshots, KMS keys, and S3 buckets in the AWS Console if you want zero recurring billing.
- To delete bootstrap resources **only after all environments are destroyed**, run `terraform -chdir=infrastructure/bootstrap destroy -var-file=bootstrap.tfvars` (after emptying the state and log S3 buckets). Note KMS keys enter a 7–30 day pending deletion window. See [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

---

## 12. Troubleshooting

| Issue | Resolution |
|---|---|
| **`AccessDenied` (IAM)** | Ensure your IAM user/role grants permissions for S3, KMS, IAM, SSM, EC2, ELBv2, ECR, RDS, Secrets Manager, and CloudWatch Logs. Run `./infraopsx doctor`. |
| **Organizations SCP `AccessDenied`** | An AWS Organizations Service Control Policy explicitly blocks service creation in your account (`scp_denied`). Switch to an unrestricted AWS account or request an SCP exception from your AWS Organization admin. |
| **Invalid or expired AWS credentials** | Re-run `aws configure --profile <name>`, refresh SSO via `aws sso login --profile <name>`, or export fresh `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_SESSION_TOKEN` variables, then run `./infraopsx validate`. |
| **Terraform initialization errors** | Verify `./infraopsx bootstrap` has been applied before running `./infraopsx plan <env>` or `./infraopsx deploy <env>`. Confirm `infrastructure/environments/<env>/backend.hcl` contains the right bucket name and `kms_key_id`. |
| **Existing S3 bucket conflicts** | S3 bucket names are globally unique across AWS. If bootstrap reports a foreign bucket or `403`, update `aws.state_bucket` in `infraopsx.yaml` and re-run `./infraopsx bootstrap`. |
| **ECR image not found during deploy** | Ensure Stage 2 built and pushed `:sha-<commit>` cleanly and `app_image_uri` uses the exact `@sha256:...` digest from `aws ecr describe-images`, not `:latest`. |
| **EC2 instances fail `/health` or `/ready`** | Check target group health in EC2 → Target Groups, inspect `aws logs tail <application_log_group_name> --since 15m`, and verify private subnets have NAT Gateway routing to reach ECR and Secrets Manager and RDS SG allows port `5432` from the EC2 security group. |
| **ALB HTTPS certificate mismatch (`prod`)** | `scripts/deploy.sh` and `scripts/rollback.sh` strictly verify TLS hostnames (never `curl -k`). Ensure `environments.prod.domain` matches the SAN/CN of `environments.prod.certificate_arn` in ACM and your DNS record points to the ALB DNS name. |
| **Docker daemon unavailable** | Start the Docker service (`sudo systemctl start docker` on Linux, or open Docker Desktop on macOS/WSL2) and ensure your user is in the `docker` group. Verify with `docker info`. |
| **GitHub OIDC authentication fails** | Confirm `github.owner`, `github.repository`, and `main` branch match the IAM trust policy `repo:<owner>/<repo>:environment:<env>`, the GitHub Environment (`dev`/`test`/`prod`) sets `AWS_ROLE_ARN` and `AWS_ACCOUNT_ID`, and `id-token: write` permission is enabled on the job. |

Additional reference guides: [docs/CLI-GUIDE.md](docs/CLI-GUIDE.md) · [docs/SECURITY.md](docs/SECURITY.md) · [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)


## Architecture Documentation

[System Architecture](docs/architecture.md)

Includes infrastructure architecture, AWS three-tier deployment, CI/CD pipeline, remote state management, security and monitoring.
