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

- Passed on Node 22.24.0: clean `npm ci --no-audit --no-fund`; the lockfile pins ESLint 10.17.0 and patched Jest `glob` 14.0.6 / `minimatch` 11.0.13 overrides.
- Passed on Node 22.24.0: `npm run lint`.
- Passed on Node 22.24.0: `npm run test:unit -- --runInBand` — 1 suite, 12 tests, including a check that raw exception text is not logged.
- Passed on Node 22.24.0: full `npm audit` and `npm audit --omit=dev` — zero vulnerabilities after the overrides.
- Initial standalone integration invocation skipped because no `TEST_DB_NAME` was configured. The final Compose-backed run used a dedicated `infraopsx_test` database and passed 1 integration test.
- Initial unit run found the injected mock logger was not a Pino logger; fixed test fixtures to use disabled Pino. A later sandbox run could not bind Supertest loopback sockets; approved escalated runs completed the unit suite.
- Passed: `node --check` over JS files in application source/scripts/tests using Node 22.
- Passed: `bash scripts/test-compose.sh` (run with approved Docker API access): Docker multi-stage build; PostgreSQL 17 container healthy; app ready/liveness/version; create/read/update/delete against PostgreSQL; stopping DB made `/ready` return 503, restarting restored readiness; stopping/restarting API caused and recovered health unavailability; dedicated PostgreSQL integration suite passed 1 test.
- Passed: test script removed its containers and Compose network while retaining the named `application_postgres-data` volume; no Docker prune or volume deletion ran. The local image and volume remain.
- First Compose attempt identified host port 5432 in use; test script now defaults to alternate host ports 15432/13000. A follow-up exposed production TLS being applied to local non-TLS PostgreSQL; Compose now explicitly selects development transport while AWS runtime stays production TLS. Final reruns passed.
- Docker daemon note: ordinary restricted `docker info` returned `permission denied` for `/var/run/docker.sock`; an explicitly approved Docker execution enabled the full test. No OS group or socket permissions were changed.

## 2026-12-13 — Infrastructure and repository checks

- Passed: `terraform fmt -check -recursive infrastructure` and `git diff --check` after final edits.
- Passed: Terraform init/validate for bootstrap, Dev, Test and Prod using AWS provider `6.75.0` and Random provider `3.9.1`; all four report `Success! The configuration is valid.`
- Passed: `scripts/static-terraform-plan.sh` for each environment using copied backend-free roots, fake credentials, skipped credential identity checks and `-refresh=false`. Plan summaries: Dev 58 add/0 change/0 destroy; Test 58/0/0; Prod 62/0/0. This only checks the planned graph against example inputs; it is not an AWS-connected plan. Full plan output remains in the temporary execution files, not this repository.
- Passed: `DB_PASSWORD=local-test-only docker compose -f docker-compose.yml config -q` (Compose syntax/interpolation only; no container started).
- Passed: `bash -n` on deployment/rollback scripts and compute user-data template.
- Passed: Python YAML parser loaded all three GitHub workflow files and `atlantis.yaml` (syntax only; not a GitHub Actions semantic/lint run).
- Failed attempt: source-root Terraform plan still requests S3 backend initialization; the static-plan helper handles this with temporary copies. A first fake-credential plan without provider skip flags attempted STS and returned `InvalidClientTokenId`; no AWS resource operation was made.
- Not run: Gitleaks, Trivy, Checkov, TFLint, Infracost, Atlantis server/workflows, ECR publish, AWS deployment/rollback, CloudWatch alarms/SNS, and AWS-backed failure tests.
- Blocked: no AWS account credentials, IAM roles, deployed resources, GitHub settings or Atlantis endpoint are configured.

## Evidence handling

Store genuine command output or sanitized screenshots in this directory. Do not include AWS identifiers, credentials, secret values, personal email addresses or production data in evidence. Planned failure cases are listed in [failure-tests.md](failure-tests.md).
