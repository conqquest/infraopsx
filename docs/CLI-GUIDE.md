# InfraOpsX CLI Guide

The `./infraopsx` CLI (packaged in `cli/infraopsx_cli/`) wraps prerequisite detection, interactive configuration, safe bootstrap, Terraform planning/applying, two-stage ECR/ASG deployment, rollback, diagnostics, and teardown.

## Invocation

Run directly from the repository root (zero external Python dependencies required):

```bash
./infraopsx --help
```

Or install into an isolated CLI tool environment on `PATH`:

```bash
pipx install ./cli
infraopsx --help
```

## Command Reference

### `infraopsx setup`
Detects your OS (`arch`, `debian`/`ubuntu`, `fedora`, `macos`, `wsl2`) and checks `python3`, `git`, `terraform` (`>= 1.10.0`), `aws` (flags v1 vs v2), `docker` + daemon reachability, `docker-compose`, `node` (`v22`), `jq`, and optional security scanners (`checkov`, `tflint`, `gitleaks`, `trivy`). Prints OS-specific installation hints without assuming `sudo`.

### `infraopsx configure`
Interactive configuration wizard that:
- Selects AWS region and auth method (`profile`, `sso`, `env`, `iam_role`).
- Validates your 12-digit AWS account ID against `aws sts get-caller-identity` when online.
- Optionally resolves the latest Amazon Linux 2023 AMI ID via AWS SSM and checks for an existing GitHub OIDC provider.
- Configures GitHub owner/repository, enabled environments (`dev`, `test`, `prod`), ALB CIDRs, optional SNS alarm email, Prod custom domain + ACM certificate ARN, and `enable_monitoring` / `enable_atlantis`.
- Writes `infraopsx.yaml`, `infrastructure/bootstrap/bootstrap.tfvars`, and enabled `terraform.tfvars` + `backend.hcl` files with `0600` permissions (never storing credentials).

### `infraopsx validate [--offline]`
- Validates `infraopsx.yaml` schema and rejects any forbidden secret keys.
- Runs `terraform fmt -check -recursive infrastructure` and `terraform validate` on initialized roots.
- With `--offline` omitted: checks `aws sts get-caller-identity` matches `aws.account_id` and probes SSM read access to detect SCP blocks early.

### `infraopsx bootstrap [--plan-only] [--yes]`
- Inspects target S3 state bucket ownership/tags (`Project=InfraOpsX`) and existing GitHub OIDC providers before planning.
- Refuses to adopt foreign S3 buckets or overwrite existing bucket policies.
- Generates `bootstrap.tfplan` (`~USD 1.05/month`), displays the plan, requires explicit confirmation (unless `--yes`), and updates environment `backend.hcl` files with the resulting KMS key ARN.

### `infraopsx plan <dev|test|prod> [--static]`
- Standard mode: verifies the environment is enabled, initializes the S3 backend, displays account/region/cost guidance, and saves `<env>.tfplan`.
- `--static`: delegates to `scripts/static-terraform-plan.sh` using placeholder credentials and `-refresh=false` (offline syntax/graph check only).

### `infraopsx deploy <dev|test|prod> [--infra-only]`
- Displays account, region, environment, and cost warnings.
- For `prod`: requires `domain` and `certificate_arn` plus typing `DEPLOY infraopsx-prod`.
- Runs Stage 1 `terraform plan` and requires approval before `terraform apply`.
- Unless `--infra-only` is set, prompts to run Stage 2: builds `./application`, scans with `trivy` if installed, pushes `sha-<commit>` to ECR, resolves its `@sha256:` digest, and executes `scripts/deploy.sh`.

### `infraopsx rollback <dev|test|prod> [target]`
Delegates to `scripts/rollback.sh <env> [lt-version|ecr-digest]`, passing `AWS_REGION`, `APP_DOMAIN` (when set), and requiring `ROLLBACK infraopsx-prod` confirmation for `prod`.

### `infraopsx status`
Displays Git branch/upstream readiness, configured account/region/bucket, live AWS STS identity, bootstrap bucket status, and live ECR/ASG/ALB/RDS status per enabled environment.

### `infraopsx destroy <dev|test|prod>`
Generates a Terraform destroy plan and requires confirmation (`y/N` for `dev`/`test`; typed `DESTROY infraopsx-prod` for `prod`) before running `terraform destroy`.

### `infraopsx doctor`
Runs end-to-end diagnostics across OS tools, Docker daemon, Git branch (`main` vs `origin/master`), `infraopsx.yaml`, AWS STS, and AWS Organizations SCP restrictions.
