# Security scanner tests

Gitleaks, Trivy and Checkov are configured as blocking checks in CI. Scanner fixture runs are not recorded as passing until CI actually executes them. Follow the safe dummy-only procedures in [failure tests](../../docs/test-results/failure-tests.md); never commit a real secret or a publicly deployable vulnerable stack.
