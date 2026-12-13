# Deployment runbook

## Before deployment

1. Confirm Terraform state and account/environment identity; inspect the Terraform plan and cost estimate.
2. Bootstrap the state bucket and GitHub OIDC roles once, then configure per-environment GitHub Environments and role ARN/account variables.
3. Publish the SHA-tagged image from the protected `main` workflow. The deploy workflow captures the registry digest and scans before publishing.
4. Confirm the target environment and image digest. Production additionally requires GitHub's protected `production` Environment approval and `PRODUCTION_DEPLOYMENT_APPROVED=true`.

No step in this repository has yet been executed against AWS. Validate exact resource names, IAM policies and parameter paths against the account first. Do not paste secrets into shell history or logs.

## Deployment automation

The GitHub `app-cd.yml` workflow performs the staged deployment. It invokes `scripts/deploy.sh` with environment name and immutable `repository@sha256:...` image URI. The script:

1. Reads current ASG Launch Template and stable/current SSM image parameters.
2. Saves the previous stable image and updates the environment image parameter.
3. Creates a new Launch Template version with the image URI in user data.
4. starts ASG Instance Refresh with health-based rollback settings.
5. Waits for refresh and ALB target health, then checks `/ready` and `/version`.
6. Marks the successful image stable; on failure it calls rollback to the previous image.

The ASG and ALB remain in place; rollback changes the application image only. It does not delete the database or infrastructure.

## Manual script use

Only after AWS deployment has been separately approved, use a short-lived OIDC-derived session with the environment role and required AWS CLI v2:

```bash
scripts/deploy.sh dev 123456789012.dkr.ecr.ap-south-1.amazonaws.com/infraopsx-dev@sha256:<digest>
scripts/rollback.sh dev
```

Production manual execution needs the explicit marker:

```bash
PRODUCTION_DEPLOYMENT_APPROVED=true scripts/deploy.sh prod <account>.dkr.ecr.ap-south-1.amazonaws.com/infraopsx-prod@sha256:<digest>
```

Review scripts before running. They depend on naming conventions and Systems Manager parameters defined by Terraform; IAM permissions must be tested in a non-production environment. Do not use a mutable `latest` tag.

## Recovery and evidence

If health validation fails, check Instance Refresh status, EC2 system/application logs, target health reasons, image digest, and `/ready`. The script records previous/current/stable digests in SSM and emits structured events to stdout. Confirm post-rollback target health and version before closing the incident. Save sanitized outputs in `docs/test-results/`; never record secret values.
