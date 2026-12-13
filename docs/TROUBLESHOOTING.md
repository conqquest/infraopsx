# InfraOpsX Troubleshooting Guide

Run `./infraopsx doctor` first to automatically check local tools, Docker, Git branch alignment, `infraopsx.yaml`, AWS STS, and AWS Organizations SCP restrictions.

## Common Issues & Fixes

### 1. `AWS Organizations Service Control Policy (SCP) explicitly denied this operation`
- **Cause:** Your AWS account is a member of an AWS Organization with a restrictive SCP (`explicit deny in a service control policy`) blocking EC2, RDS, S3, or SSM.
- **Fix:** Switch to a standalone/unrestricted AWS account or ask your AWS Organization administrator to remove the blocking SCP.

### 2. `AWS SSO session has expired` or `Unable to locate credentials`
- **Cause:** Profile credentials are missing or SSO token expired.
- **Fix:** Run `aws sso login --profile <profile>` (for SSO), `aws configure --profile <profile>`, or export `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` in your shell when `auth_method: env`.

### 3. `Docker CLI installed, but daemon socket is unreachable`
- **Cause:** Docker daemon is stopped or your user lacks socket permissions.
- **Fix:** Start Docker (`systemctl start docker` or Docker Desktop on macOS/WSL2) and add your user to the `docker` group (`sudo usermod -aG docker $USER`, then re-login).

### 4. `Git mismatch: local 'main' tracks 'origin/master'`
- **Cause:** GitHub remote uses `master` while all workflows and Atlantis expect `main`.
- **Fix:** Push `git push -u origin main:main`, set `main` as the default branch in GitHub Repository Settings → Branches, and delete `origin/master`.

### 5. `Refusing to adopt foreign S3 bucket` during `./infraopsx bootstrap`
- **Cause:** `aws.state_bucket` already exists without `Project=InfraOpsX` tags or in another AWS account.
- **Fix:** S3 bucket names are globally unique—choose a new `aws.state_bucket` (`3–58` chars) in `infraopsx.yaml` via `./infraopsx configure`.

### 6. `Account already has GitHub OIDC provider`
- **Cause:** AWS allows one `token.actions.githubusercontent.com` OIDC provider per account.
- **Fix:** Set `deployment.create_github_oidc_provider: false` and `deployment.existing_github_oidc_provider_arn: arn:aws:iam::<acct>:oidc-provider/token.actions.githubusercontent.com` in `infraopsx.yaml`.

### 7. `Production HTTPS validation is blocked`
- **Cause:** `PROD_APP_DOMAIN` / `APP_DOMAIN` is missing or invalid.
- **Fix:** Set `environments.prod.domain` (matching your ACM certificate SAN) and GitHub Environment variable `PROD_APP_DOMAIN`. Never disable TLS verification.

### 8. `Instance Refresh failed` or `/ready` returns `503`
- **Fix:** Inspect `/var/log/infraopsx-bootstrap.log` via AWS Systems Manager Session Manager and CloudWatch Log Group `/infraopsx/<env>/application`. Verify RDS security group (`5432` from `app` SG), `global-bundle.pem` TLS mount, and Secrets Manager access. Run `./infraopsx rollback <env>` to restore the prior healthy Launch Template version.

See also [docs/deployment/troubleshooting.md](deployment/troubleshooting.md).
