# Deployment runbook

## Two-stage initial deployment

Infrastructure provisioning and application rollout are intentionally separated to avoid a circular dependency between ECR creation and ASG capacity:

1. **Bootstrap:** Apply `infrastructure/bootstrap` once after review to create the KMS-encrypted S3 state bucket, state access-log bucket, GitHub OIDC provider, and per-environment deployment roles.
2. **Stage 1 (Infrastructure):** Apply `infrastructure/environments/<env>` with `app_image_uri = null`. Terraform provisions the VPC, VPC Flow Logs, security groups, KMS key, RDS PostgreSQL, Secrets Manager secrets, ECR repository, ALB, Launch Template, Monitoring/SNS, and an ASG with `min_size = 0` and `desired_capacity = 0`. No EC2 instances launch before an ECR image exists.
3. **Stage 2 (Application):** Trigger `app-cd.yml` on `main` (or run `scripts/deploy.sh <env> <ecr-image-uri@sha256:digest>`). Stage 2 builds and scans the image, pushes the immutable `sha-<commit>` tag to ECR, resolves its exact SHA-256 digest, creates a new Launch Template version with that digest embedded directly in `UserData`, scales the ASG from `0` to its target capacity (or runs a rolling Instance Refresh), and validates ALB target health, `/ready`, and `/version`.

## Before deployment

1. Confirm Terraform state and account/environment identity; inspect the Terraform plan and cost estimate.
2. Bootstrap the state bucket and GitHub OIDC roles once, then configure per-environment GitHub Environments (`dev`, `test`, `prod`), `AWS_ACCOUNT_ID`, `AWS_ROLE_ARN`, and (for `prod`) `PROD_APP_DOMAIN`.
3. Ensure `main` branch migration and CI checks (`Application CI`, `Terraform checks`) are active before relying on `app-cd.yml`.
4. Production additionally requires GitHub's protected `prod` Environment approval, `PRODUCTION_DEPLOYMENT_APPROVED=true`, and a valid `APP_DOMAIN` matching the ACM certificate SAN (never disable TLS verification).

No step in this repository has yet been executed against AWS. Validate exact resource names, IAM policies and parameter paths against the account first. Do not paste secrets into shell history or logs.

## Deployment automation

The GitHub `app-cd.yml` workflow performs the staged deployment. It invokes `scripts/deploy.sh` with environment name and immutable `repository@sha256:...` image URI. The script:

1. Pre-validates environment, SHA-256 image URI, production approval, and (for `prod`) strict `APP_DOMAIN` presence before mutating AWS resources.
2. Inspects the ASG Launch Template and verifies no Instance Refresh is currently active.
3. Creates a new immutable Launch Template version with the exact ECR digest embedded directly into `UserData` (EC2 instances never read a mutable SSM image pointer at boot).
4. If the ASG is at `desired_capacity = 0` (Stage 1 → Stage 2), scales the ASG to its configured `TargetMinSize`/`TargetDesiredCapacity` tags and waits for ALB target health; otherwise updates the ASG Launch Template version and starts an Instance Refresh with `AutoRollback: true`.
5. Validates ALB target health, `/ready`, and `/version` (over strict HTTPS against `APP_DOMAIN` in `prod`).
6. Records `stable-lt-version`, `previous-stable-lt-version`, `stable-image`, `previous-stable-image`, and bounded `/infraopsx/<env>/deployment-history` metadata in SSM. On failure, initial Stage 1→2 deploys scale back to `0`, while rolling updates restore and validate the previous stable Launch Template version without modifying unrelated infrastructure or databases.

The ASG and ALB remain in place; rollback changes the application Launch Template version only. It does not delete the database or infrastructure.

## Manual script use

Only after AWS deployment has been separately approved, use a short-lived OIDC-derived session with the environment role and required AWS CLI v2:

```bash
scripts/deploy.sh dev 123456789012.dkr.ecr.ap-south-1.amazonaws.com/infraopsx/dev/api@sha256:<digest>
scripts/rollback.sh dev
```

Production manual execution needs the explicit approval marker and `APP_DOMAIN`:

```bash
PRODUCTION_DEPLOYMENT_APPROVED=true APP_DOMAIN=api.infraopsx.example.com \
  scripts/deploy.sh prod <account>.dkr.ecr.ap-south-1.amazonaws.com/infraopsx/prod/api@sha256:<digest>
```

Review scripts before running. They depend on naming conventions and Systems Manager parameters defined by Terraform; IAM permissions must be tested in a non-production environment. Do not use a mutable `latest` tag.

## Recovery and evidence

If health validation fails, check Instance Refresh status, EC2 system/application logs, target health reasons, image digest, and `/ready`. The script records previous/current/stable digests in SSM and emits structured events to stdout. Confirm post-rollback target health and version before closing the incident. Save sanitized outputs in `docs/test-results/`; never record secret values.
