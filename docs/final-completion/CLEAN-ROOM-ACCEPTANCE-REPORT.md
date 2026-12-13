# InfraOpsX — Clean-Room Acceptance Test Report

Date: 2026-12-13  
Repository: `/home/kalu/Coding/infraopsx`  
Test scope: Isolated clean-checkout simulation for a new developer without existing configuration, personal AWS credentials, cached providers, or preinstalled `node_modules`.

> **Verification boundary:** All tests below verified local execution, offline/static Terraform validation, or mocked AWS CLI/Terraform safeguards. **No live AWS resources were provisioned or destroyed, no personal AWS credentials were used, and real AWS deployment + hosted GitHub Actions runs remain UNVERIFIED.**

---

## 1. Clean-Room Test Environment Setup

A fresh copy of the repository was extracted into a disposable temporary directory using `tar`, explicitly excluding all machine-local state, dependencies, and generated configuration:

- Excluded: `infraopsx.yaml`, `node_modules`, `.terraform`, `*.tfvars`, `backend.hcl`, `*.tfstate*`, `__pycache__`, `.pytest_cache`
- Isolated `$HOME` directory (no `~/.aws`, no `~/.nvm`, no user config)
- Metadata service disabled (`AWS_EC2_METADATA_DISABLED=true`) and all `AWS_*` environment variables unset
- Mock `aws` and `terraform` shims prepended to `$PATH` (with `apply`/`destroy` explicitly failing if ever invoked; `terraform fmt` and `terraform version` delegated to real Terraform binary)

---

## 2. Clean-Room Defects Found & Fixed

During clean-room execution, five reproducible defects and hidden-dependency issues were uncovered and fixed:

| # | File | Defect Discovered in Clean Room | Fix Applied |
|---|---|---|---|
| 1 | `scripts/test-compose.sh` | Unconditionally ran `source "$HOME/.nvm/nvm.sh"`, failing on clean hosts where `node` is installed globally or `$HOME` is empty. | Guarded sourcing with `if [[ -s "$HOME/.nvm/nvm.sh" ]]; then ... fi`. |
| 2 | `cli/infraopsx_cli/config.py` | `generate_terraform_files` generated unaligned `=` in `.tfvars`, causing `./infraopsx validate` (`terraform fmt -check`) to fail right after `./infraopsx configure`. | Added `_format_tfvars` alignment helper matching `terraform fmt`. |
| 3 | `cli/infraopsx_cli/cli.py`, `commands.py` | `./infraopsx plan bootstrap` rejected `bootstrap` as an invalid environment name. | Added `bootstrap` support to `plan` delegating to `--plan-only` bootstrap. |
| 4 | `cli/infraopsx_cli/platform_info.py` | Non-zero `aws --version` output was misreported as `AWS CLI v1 detected`, and standalone `docker-compose` v1 wasn't checked. | Added explicit `not ok_cmd` / unparseable version messages and `docker-compose --version` fallback. |
| 5 | `cli/infraopsx_cli/yaml_io.py` | Zero-dependency YAML fallback `_fallback_load` failed to parse same-indent YAML lists (`alb_ingress_cidrs:` followed by `- 10.0.0.0/8`) emitted by PyYAML, failing when `PyYAML` is absent (`python3 -S`). | Updated `_fallback_load` to handle same-indent lists and inline bracket lists `[...]`; added unit test coverage. |

---

## 3. Clean-Room Acceptance Scenarios & Observed Results

### A. CLI Onboarding, Configuration & Permissions (Mocked AWS / Local Terraform `fmt`)
- `./infraopsx --help`: Printed command usage and subcommands (`setup`, `configure`, `validate`, `bootstrap`, `plan`, `deploy`, `rollback`, `status`, `destroy`, `doctor`), exit `0`.
- `./infraopsx setup`: Detected OS (`arch`) and verified Python `3.14.10`, Git `2.56.1`, Terraform `v1.16.0`, Docker `29.10.1`, Compose `5.8.1`, Node `v22.24.0`, jq `1.8.2`.
- Unconfigured `./infraopsx doctor`: Returned exit `1` with `[WARN] infraopsx.yaml not found. Run './infraopsx configure'.`.
- `./infraopsx configure`:
  - Rejected `123` (`AWS account ID must be exactly 12 digits.`).
  - Flagged `999999999999` against mocked STS `111122223333` (`does not match active STS account`).
  - Auto-resolved AL2023 AMI (`ami-0123456789abcdef0`) via mocked SSM.
  - Created `0600` files: `infraopsx.yaml`, `infrastructure/bootstrap/bootstrap.tfvars`, `infrastructure/environments/dev/{terraform.tfvars,backend.hcl}`, `infrastructure/environments/prod/{terraform.tfvars,backend.hcl}`.
  - Did not create `test` files when `test` was disabled.
  - Verified `git status --short` reported `0` untracked/unignored config or `.tfvars`/`.hcl` files.
- `./infraopsx configure` with existing OIDC (`MOCK_AWS_MODE=existing_oidc`): Detected `arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com` and wrote `create_github_oidc_provider: false` + `existing_github_oidc_provider_arn`.
- `./infraopsx validate`: Passed schema check, `terraform fmt -check -recursive infrastructure`, mocked STS, and mocked SSM (`0`).
- Bare-Python stdlib verification (`python3 -S "$CLEAN_ROOT/infraopsx" validate --offline`): Verified `yaml_io` fallback parses wizard-generated `infraopsx.yaml` cleanly without `PyYAML` (`[OK] Configuration schema valid`, `[OK] Terraform formatting check passed.`).
- `./infraopsx doctor`: Flagged `main -> origin/master` mismatch (`doctor_rc=1`); returned `[OK] All diagnostic checks passed.` (`0`) when `main` tracks `origin/main`.

### B. Safeguards & Negative AWS Fault-Injection Cases (Mocked AWS & Mocked Terraform)
- `./infraopsx plan bootstrap`, `./infraopsx plan dev`, `./infraopsx plan prod --static`, `./infraopsx status`: All succeeded (`0`).
- `./infraopsx bootstrap` declined (`n`): Cancelled safely before apply (`0`).
- `./infraopsx deploy dev` declined Stage 1 apply (`n`): Aborted before apply (`0`).
- `./infraopsx deploy prod` with `yes` instead of `DEPLOY infraopsx-prod`: Rejected (`1`, `Production confirmation did not match. Aborting.`).
- `./infraopsx destroy prod` with `DESTROY dev` instead of `DESTROY infraopsx-prod`: Rejected (`1`, `Confirmation mismatch. Destroy cancelled.`).
- `./infraopsx destroy dev` declined (`n`): Cancelled (`0`).
- `./infraopsx deploy test` (when `test` disabled): Rejected (`1`, `Environment 'test' is disabled in infraopsx.yaml`).
- `./infraopsx rollback prod` with wrong phrase: Rejected (`1`, `Production rollback aborted.`).
- `MOCK_AWS_MODE=missing_creds` (`validate`): Rejected (`1`, `AWS credentials are not configured or have expired.`).
- `MOCK_AWS_MODE=wrong_account` (`validate`): Rejected (`1`, STS account mismatch).
- `MOCK_AWS_MODE=scp_denied` (`plan bootstrap`): Rejected (`1`, `AWS Organizations Service Control Policy (SCP) explicitly denied this operation.`).
- `MOCK_AWS_MODE=foreign_bucket` (`plan bootstrap`): Rejected (`1`, `Refusing to adopt foreign S3 bucket or overwrite its bucket policy.`).

### C. Clean-Room Application & CLI Test Suites
- Clean-room `application`: `npm ci --no-audit --no-fund`, `npm run lint`, and `npm run test:unit` passed (`13/13` tests).
- Clean-room `tests/cli`: `python3 -m unittest discover -s tests/cli -v` passed (`16/16` tests).

---

## 4. Verification Classification Matrix

| Area | Local / Offline | Mocked AWS | Static Terraform | Live AWS / GitHub |
|---|---:|---:|---:|---:|
| CLI onboarding, config `0600`, gitignore, `-S` YAML | Verified | Verified | — | — |
| Bootstrap foreign-bucket / OIDC / SCP / creds guards | Verified | Verified | — | — |
| Prod typed confirm & destroy guards | Verified | Verified | — | — |
| Application (`npm ci`, ESLint, Jest 13/13) | Verified | — | — | — |
| Terraform (`fmt`, `validate`, static `dev`/`test`/`prod` plans) | Verified | — | Verified | **Not verified** |
| Real AWS `bootstrap`, `deploy`, `rollback`, `destroy`, ALB/RDS live traffic | — | Mocked only | — | **Not verified** |
| Hosted GitHub Actions OIDC runs & Atlantis webhook | — | — | — | **Not verified** |
