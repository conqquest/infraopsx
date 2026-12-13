# Cross-component integration tests

The current PostgreSQL-backed API integration test lives under `application/tests/integration/` and is run by Application CI with an isolated PostgreSQL service. The repository-level directory is reserved for end-to-end checks that require Docker or AWS. No such AWS integration has run yet.
