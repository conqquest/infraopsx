# InfraOpsX Deployment & Rollback Guide

## Two-Stage Deployment Architecture

InfraOpsX avoids the classic ECR/ASG circular dependency using a two-stage flow:
1. **Stage 1 (Infrastructure):** Terraform provisions VPC, subnets, NAT Gateway, security groups, KMS, RDS PostgreSQL, Secrets Manager, ECR repository, ALB, Launch Template, and an ASG at **`desired_capacity = 0`** (`app_image_uri = null`).
2. **Stage 2 (Application):** Docker builds and Trivy-scans the API image, pushes an immutable `sha-<commit>` tag to ECR, resolves its exact `@sha256:...` digest, creates a new Launch Template version embedding that digest directly in `UserData`, scales the ASG from `0` (or starts an Instance Refresh with `AutoRollback: true`), and verifies ALB target health, `/ready`, and `/version`.

## Deploying via CLI

```bash
# 1. Inspect plan first
./infraopsx plan dev

# 2. Deploy Dev (interactive approval before Stage 1 apply and before Stage 2 rollout)
./infraopsx deploy dev
```

For `test` and `prod` (enable them in `infraopsx.yaml` first):
```bash
./infraopsx deploy test
./infraopsx deploy prod   # Requires domain + ACM certificate ARN + typing 'DEPLOY infraopsx-prod'
```

## Deploying via GitHub Actions

1. Push your repository to GitHub with default branch **`main`** (see [Friend AWS Deployment Guide](final-completion/FRIEND-AWS-DEPLOYMENT-GUIDE.md)).
2. Create GitHub Environments `dev`, `test`, and `prod` (add manual reviewer approval on `prod`).
3. Set Environment variables `AWS_ACCOUNT_ID`, `AWS_ROLE_ARN`, `AWS_REGION`, and (for `prod`) `PROD_APP_DOMAIN`.
4. Pushing to `main` triggers `Application CI` → `Application CD` (`deploy-dev` → `deploy-test` → `deploy-prod`).
5. **Atlantis (optional):** Controlled by `deployment.enable_atlantis` in `infraopsx.yaml`. Users who do not deploy an Atlantis server can rely solely on `./infraopsx` and GitHub Actions.

## Production HTTPS Validation

Production requires both `environments.prod.domain` and `environments.prod.certificate_arn` in `infraopsx.yaml` (and `PROD_APP_DOMAIN` in GitHub). `scripts/deploy-common.sh` validates `https://<domain>/ready` and `/version` with strict TLS verification and **fails closed** if the domain is missing rather than falling back to `curl -k`.

## Rollback & Cleanup

```bash
# Roll back to previous stable Launch Template version (or specify version/digest)
./infraopsx rollback dev

# Destroy environment after testing (Prod requires typing 'DESTROY infraopsx-prod')
./infraopsx destroy dev
```

Rollback only changes the Launch Template version on the ASG; it never destroys RDS or VPC infrastructure. See also [docs/deployment/runbook.md](deployment/runbook.md).
