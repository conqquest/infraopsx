# Reliability and security failure-test plan

These procedures are evidence templates. A scenario is not marked passed until actual command output or AWS evidence is recorded. No AWS-backed test has been run.

| Scenario | Safe method | Current evidence/status |
|---|---|---|
| Application container failure | Compose smoke script stops/restarts API and validates readiness recovery | Passed locally; container and network removed, named volume retained |
| Database connectivity failure | Compose smoke script stops/restarts PostgreSQL and checks `/ready` returns 503 then recovers | Passed locally; named volume retained |
| Failed health check | Stop the local PostgreSQL service and query API `/ready`, then restore the DB | Passed: returns 503 while DB is stopped and returns ready after DB restart; dedicated unhealthy-image rollout remains untested |
| Failed deploy and rollback | Use a disposable Dev ASG and a deliberately unhealthy digest; inspect SSM stable/current values and Instance Refresh status | Not run; needs AWS approval, deployed Dev resources and cost approval |
| EC2 termination and ASG recovery | Terminate one Dev instance only after explicit approval; verify replacement becomes healthy | Not run; AWS action is destructive and needs explicit approval |
| Vulnerable image | Trivy scan an isolated old public base image; require a non-zero scanner result | CI scan is configured; scenario not run locally |
| Secret detection | Generate a dummy key string in a temporary directory at runtime; Gitleaks must exit non-zero | CI scan is configured; scenario not run locally |
| Terraform security violation | Run Checkov on an isolated fixture with world-open SSH or public RDS; require non-zero result | Checkov configured in CI; fixture run pending |
| CloudWatch alarm | In Dev only, lower an alarm threshold or inject safe test load, observe ALARM then OK | Not run; needs deployed infrastructure and approval |
| SNS notification | Confirm an email subscription and trigger a Dev alarm | Not run; needs AWS, mailbox confirmation and approval |

## Evidence capture format

For each run, add a dated entry to `docs/test-results/results.md` containing the exact safe environment, command/workflow run ID, expected behavior, actual output, and cleanup result. Redact account identifiers if project sharing requires it. Never paste credentials, secret JSON, database URLs or state content.

Do not perform production failure injection or termination tests. Do not destroy stacks as cleanup without explicit approval.
