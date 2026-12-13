# Verification record

Record commands and their real outcomes. AWS and Docker integration claims must only be added after those tests actually execute.

## 2026-12-13 — Phase A environment

- Node through nvm: `v22.24.0`, npm `10.9.9`; Node `v24.19.0` retained.
- Terraform CLI: `v1.16.0`.
- Docker CLI `29.10.1`; Compose `5.8.1`; daemon request denied for `/var/run/docker.sock`.
- AWS CLI `1.46.1` (v1); Git `2.56.1`.
- Locale warning resolved in development environment; `localectl` could not connect to system bus in this session.
- No AWS credentials or AWS resources configured.

## 2026-12-13 — Application and local configuration

- Passed: `npm ci --no-audit --no-fund` generated/used the committed lockfile. First execution used system Node 24 and printed an engine warning; subsequent verification explicitly selected Node 22.24.0.
- Passed on Node 22.24.0: `npm run lint`.
- Passed on Node 22.24.0: `npm run test:unit -- --runInBand` — 1 suite, 11 tests.
- Integration suite executed: 1 test skipped because `TEST_DB_NAME` / dedicated PostgreSQL service was not configured. This is not an integration pass.
- Initial unit run found the injected mock logger was not a Pino logger; fixed test fixture to use disabled Pino. A later sandbox run could not bind Supertest loopback sockets; approved escalated run completed the unit suite.
- Passed: `node --check` over JS files in application source/scripts/tests using Node 22.
- Blocked: Docker build and Compose health/CRUD checks; session cannot access Docker Engine socket.

## 2026-12-13 — Infrastructure and repository checks

- Passed: `terraform fmt -recursive infrastructure` and `git diff --check` at the time recorded (rerun after final edits).
- Passed: `terraform init -backend=false` for Dev after provider download was permitted; AWS provider `6.75.0` and Random provider `3.9.1` downloaded, and Terraform wrote the Dev lock file.
- Passed: Terraform Dev validation once with an AWS provider warning that `triggers = ["launch_template"]` was redundant; the setting was removed. Revalidation is pending.
- Not run: Terraform static plans for all environments; no plan is an AWS deployment and no apply/destroy has run.
- Not run: Gitleaks, Trivy, Checkov, TFLint, Infracost, Atlantis server/workflows, ECR publish, AWS deployment/rollback, CloudWatch alarms/SNS, or failure tests.
- Blocked: no AWS account credentials, IAM roles, deployed resources, GitHub settings or Atlantis endpoint are configured.

## Evidence handling

Store genuine command output or sanitized screenshots in this directory. Do not include AWS identifiers, credentials, secret values, personal email addresses or production data in evidence. Planned failure cases are listed in [failure-tests.md](failure-tests.md).
