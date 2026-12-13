# Faculty demonstration and viva

## Safe demonstration checklist

1. Show the repository structure, README progress table, and Phase A environment record.
2. Select Node 22 with nvm; show `npm ci`, lint and Jest unit-test output.
3. Explain CRUD validation, parameterized SQL, migration, readiness/liveness split and secret redaction.
4. If Docker daemon is available, run Compose, demonstrate CRUD/readiness, stop PostgreSQL and show readiness changes, then restore it. Do not erase volumes as part of the demo.
5. Walk through the Terraform module graph, three independent state keys, S3 locking and network tiers. Run format/validate/plan only; do not apply without the owner's explicit approval.
6. Walk through GitHub OIDC trust restrictions, CI scans, protected environment promotion, digest pinning and the rollback script.
7. Explain the dashboard/alarm/SNS design and cost model. Clearly label AWS portions as configuration-only until real account evidence exists.
8. Show only genuine, sanitized outputs in `docs/test-results/` and screenshots in `docs/screenshots/`.

No live AWS demonstration has been executed yet because the local AWS account is restricted by an Organization SCP; live AWS execution is handed off via [the friend AWS deployment guide](final-completion/FRIEND-AWS-DEPLOYMENT-GUIDE.md). Never imply a mock/static plan is an AWS deployment.

## Viva questions and concise answers

1. **Why separate Dev, Test and Prod roots?** Independent state and variable boundaries reduce accidental cross-environment changes and permit environment-specific controls.
2. **What is Terraform state locking?** A mutual-exclusion mechanism that prevents concurrent writers from corrupting a state snapshot. This design uses the S3 backend's native lockfile.
3. **Why keep RDS private?** The database accepts traffic only from the application security group and has no public route.
4. **Why parameterized SQL?** Values are sent separately from SQL text, reducing SQL injection risk.
5. **Why distinguish `/health` and `/ready`?** Liveness asks whether the process is running; readiness checks whether it can serve requests using its database dependency.
6. **Why GitHub OIDC?** It exchanges a constrained GitHub identity token for short-lived AWS credentials rather than storing permanent keys.
7. **Why pin an image digest?** A digest identifies immutable image content, so rollout and rollback reference exact bytes.
8. **How does deployment rollback work?** Each Launch Template version embeds its own immutable ECR digest in `UserData` (never a mutable runtime SSM pointer). ASG Instance Refresh enables `AutoRollback`, and `scripts/rollback.sh` restores and validates the previous stable Launch Template version.
9. **Does rollback destroy infrastructure?** No; it restores the prior Launch Template version. Terraform destruction is separate and approval-gated.
10. **Why ECR immutable tags and scanning?** Immutable SHA tags prevent replacement; scanning identifies known vulnerable package layers before deployment.
11. **What does Atlantis add?** PR-scoped Terraform plans and policy checks, with apply tied to repository workflow and protected checks.
12. **How is solo review handled?** Self-review is documented, with branch protection and required automation; it is not represented as independent peer review.
13. **What is the largest cost driver?** Continuously running NAT gateways, then ALB/compute/database/Public IPv4. Current estimate is a planning range and needs calculator verification.
14. **Which tests have actually run?** Local lint, 13 Jest unit tests, Compose + PostgreSQL integration tests, `npm audit`, Gitleaks, Trivy, Checkov (`222/0/45`), TFLint, Terraform `fmt`/`validate`/Stage 1 static plans, and 7 mocked deploy/rollback scenarios passed locally; live AWS deployment and hosted GitHub Actions runs remain pending execution in an unrestricted AWS account.
15. **How do you protect secrets in Terraform?** Outputs suppress values, but state may contain sensitive inputs and therefore needs encrypted, restricted, versioned storage and controlled recovery.
