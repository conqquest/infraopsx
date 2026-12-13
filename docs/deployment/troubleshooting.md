# Troubleshooting

## Application development

- **`npm ci` reports an engine mismatch:** select Node 22 with `nvm use 22`; the project intentionally targets Node `>=22 <23`.
- **Application fails before listening:** check required env field names and `DB_PASSWORD` presence. Startup errors list field names only; inspect local configuration without printing passwords.
- **`/health` is 200 but `/ready` is 503:** the process is alive but PostgreSQL is not reachable. Verify hostname, port, DB name/user and database security group; do not log the password.
- **Integration test skips:** set `TEST_DB_NAME` to an isolated database ending in `_test`, and configure the `TEST_DB_*` variables. Never point tests at shared or production data.

## Docker

- **Permission denied on `/var/run/docker.sock`:** Docker CLI access is separate from daemon access. Have the machine administrator grant the normal Docker access path, then re-login and verify `docker info`. No socket mode or group change is performed by this project.
- **Compose rejects missing `DB_PASSWORD`:** supply a local-only value in an ignored `application/.env` or the shell. Do not commit `.env`.
- **Database health is slow:** wait for `pg_isready`; Compose gates API start on DB health. Inspect `docker compose logs db` without printing environment dumps.

## Terraform and Atlantis

- **Backend init requires S3:** normal roots intentionally require the bootstrapped bucket. Static CI plans use `scripts/static-terraform-plan.sh` to make a disposable no-backend copy; never point a production plan at a fake backend.
- **Backend lock remains:** inspect the lock owner/process and backend state object first. Do not delete a `.tflock` manually unless confirming the writer is dead and following the recovery procedure in [state recovery](terraform-state.md).
- **`terraform validate` fails:** run `terraform fmt -recursive infrastructure`, initialize the relevant root with its lock file, then read the first provider/module error. Never edit lock files by hand.
- **Atlantis has missing input variables:** provide the correct environment variables or ignored runner-side tfvars. Do not place DB credentials in PR comments or repository vars.

## Deployment and operations

- **Image digest is rejected:** verify image URI environment (`dev`/`test`/`prod`), repository path (`infraopsx/<env>/api`), registry matching `AWS_REGION`, and `@sha256:<64 lowercase hex>` digest.
- **Stage 1 ASG has 0 running instances:** expected when `app_image_uri = null`. Run Stage 2 (`app-cd.yml` or `scripts/deploy.sh`) to push an image to ECR and scale the ASG from `0` to `TargetDesiredCapacity`.
- **Prod HTTPS validation fails (`APP_DOMAIN` missing or TLS mismatch):** set `PROD_APP_DOMAIN` / `APP_DOMAIN` to a DNS hostname matching the ACM certificate SAN. Never disable certificate verification (`curl -k`).
- **AWS Organizations SCP explicit deny:** check `aws sts get-caller-identity` and verify the target AWS account is not restricted by an Organization Service Control Policy blocking EC2/RDS/S3/SSM.
- **Instance Refresh does not converge:** inspect refresh status, ASG activity, instance bootstrap logs (`/var/log/infraopsx-bootstrap.log`), RDS CA bundle download, and target health. Confirm the AMI has Docker/AWS CLI v2 packages and the instance role can read its Secrets Manager/ECR paths.
- **`/ready` fails after rollout:** check RDS reachability, `global-bundle.pem` TLS mount (`NODE_EXTRA_CA_CERTS`), app-secret JSON fields, provisioning bootstrap logs, and DB grants. Restore the previous stable Launch Template version through `scripts/rollback.sh` after review.
- **SNS receives no alarm:** confirm the email subscription, alarm state/actions and SNS topic subscription confirmation. Do not change production thresholds to test; use Dev only with approval.

Do not include credentials, full secret JSON, state files, or unredacted database errors in troubleshooting evidence.
