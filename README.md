# InfraOpsX

**Automated Multi-Environment AWS Infrastructure Provisioning and DevSecOps Platform using Terraform, Atlantis and GitHub Actions**

InfraOpsX is a solo-developed academic project that demonstrates a production-inspired, three-environment AWS delivery platform in `ap-south-1` (Mumbai). It contains a small PostgreSQL task API, container build and local Compose configuration, Terraform modules, GitHub Actions and Atlantis configuration, secure deployment/rollback scripts, and operational documentation.

> **Safety:** No AWS resources have been provisioned. Terraform `apply`/`destroy`, production deployment, remote Git changes and destructive tests require the owner's explicit approval. No AWS credentials are stored in this repository.

## Progress tracker

| Phase | Status | Evidence |
|---|---|---|
| B — API | Tested | Node 22 clean install, lint, 12 unit tests, PostgreSQL integration test and npm audit (0 advisories). [Results](docs/test-results/results.md) |
| C — Docker | Tested | Multi-stage image built; Compose health, endpoints, CRUD, API/DB outage recovery and PostgreSQL integration passed. Named volume retained. |
| D — AWS infrastructure | Tested | All four Terraform roots validate; isolated no-refresh example plans report Dev/Test 58 adds each and Prod 62 adds; no AWS state or apply. |
| E — Remote state | Tested | S3 backend/lock configuration validates; native S3 lockfile selected; no S3 backend has been created or contacted. |
| F — ECR | Tested | Registry module is included in all three static plans; no ECR repository/image was created or published. |
| G — GitHub Actions | Implemented | CI, Terraform checks, and staged OIDC CD workflows added; GitHub-hosted execution not available locally. |
| H — Atlantis | Implemented | Projects, policy workflow and solo-governance documentation added; no Atlantis server/webhook configured. |
| I — DevSecOps | Implemented | Gitleaks, Trivy, Checkov, OIDC, Secrets Manager and scoped IAM configured; scanners not run locally. |
| J — Deployment/rollback | Implemented | Digest-pinned ASG/Instance Refresh scripts and health checks added; AWS integration and failure rollback not run. |
| K — Monitoring | Implemented | CloudWatch dashboard, log group, alarms and optional SNS email subscription configured. |
| L — Reliability tests | In progress | Local Compose API/DB outage and recovery scenarios pass; AWS rollout, ASG, scanner and monitoring failure tests remain pending. |
| M — Documentation/demo | Implemented | Architecture, operations, security, costs, test evidence and viva/demo material documented. |

“Implemented” means configuration/code exists; it does not assert that an AWS or hosted CI integration has been exercised. See the [verification record](docs/test-results/results.md) for actual outcomes and blockers.

## Architecture

```mermaid
flowchart LR
  Dev[Developer] --> PR[GitHub PR]
  PR --> Atlantis[Atlantis plan + policy checks]
  Atlantis --> Approval[Protected review / apply]
  Approval --> TF[Terraform Dev / Test / Prod]
  TF --> AWS[AWS ap-south-1]
  Dev --> Actions[GitHub Actions CI]
  Actions --> Scan[Gitleaks + tests + Trivy]
  Scan --> ECR[ECR immutable SHA image]
  ECR --> CD[OIDC staged deployment]
  CD --> ALB[Public ALB]
  ALB --> ASG[Private EC2 Auto Scaling Group]
  ASG --> RDS[Private encrypted PostgreSQL]
  AWS --> Obs[CloudWatch + SNS]
  TF --> State[Versioned S3 state + native lockfile]
```

Detailed diagrams and trust boundaries: [architecture overview](docs/architecture/overview.md).

## Technology

- Node.js 22 LTS, Express, PostgreSQL, Jest, ESLint
- Docker multi-stage image and Docker Compose for local development
- Terraform 1.16, AWS provider, reusable modules
- AWS VPC, ALB, EC2 Launch Templates/ASGs, RDS PostgreSQL, ECR, S3, KMS, Secrets Manager, CloudWatch, SNS
- GitHub Actions with OIDC; Atlantis for pull-request Terraform workflow
- Gitleaks, Trivy, Checkov, TFLint and optional Infracost

## Repository map

```text
.github/workflows/       Application CI/CD and Terraform checks
application/             API, PostgreSQL migration, tests and container files
atlantis/                Atlantis server/repository setup examples
infrastructure/bootstrap/ State bucket and GitHub OIDC bootstrap
infrastructure/modules/  Reusable AWS infrastructure modules
infrastructure/environments/{dev,test,prod}/ Independent roots and backend examples
scripts/                 ASG digest deployment and rollback automation
docs/                    Architecture, environment, security and operations evidence
tests/                   Cross-component integration/infrastructure/security test notes
tests/                   Reserved cross-component test structure
```

## Local setup

Phase A setup is retained in [docs/environment-setup.md](docs/environment-setup.md). Use Node 22 through nvm. Docker CLI availability does not mean the daemon is available; check with `docker info` before relying on Compose.

```bash
cd application
cp .env.example .env
# Set a local-only DB_PASSWORD in .env (never commit it).
npm ci
npm run lint
npm run test:unit
npm run test:integration
```

The integration suite requires a dedicated PostgreSQL database whose name ends in `_test`; it intentionally refuses other database names. To run the reproducible local build/health/CRUD/outage/integration checks, use `bash scripts/test-compose.sh`. It removes containers and the network on exit while preserving the named PostgreSQL volume. For an interactive stack, follow [application/README.md](application/README.md) and use `docker compose up --build`.

## API

Base URL: `http://localhost:3000`. See [API reference](docs/deployment/api.md).

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/tasks` | List tasks |
| GET | `/api/tasks/:id` | Fetch one UUID task |
| POST | `/api/tasks` | Create a task |
| PUT | `/api/tasks/:id` | Update title, description or status |
| DELETE | `/api/tasks/:id` | Delete a task |
| GET | `/health` | Process liveness |
| GET | `/ready` | Database readiness |
| GET | `/version` | Application version/environment |

SQL values are parameterized; validation and errors are centralized. `/health` stays independent of the DB so load balancer liveness is not confused with dependency readiness.

## Terraform and AWS

Dev, Test and Prod use separate Terraform roots and state keys. Copy the `.example` files to local ignored files and supply an approved AWS account ID, AL2023 AMI ID, and immutable ECR digest. Prod requires an ACM certificate and enables multi-AZ RDS, deletion protection, and two NAT gateways. Resource sizes and network topology are intentionally configurable.

Remote state uses S3 versioning, encryption, public access blocking, TLS-only bucket policy and Terraform's native S3 lockfile (`use_lockfile = true`); DynamoDB locking is not selected because current Terraform supports native S3 locking. Bootstrap is a separate one-time stack. Follow [state/bootstrap/recovery instructions](docs/deployment/terraform-state.md).

Terraform validation and plan are not equivalent to deployment. **Do not run `apply` or `destroy`** until reviewing the plan and cost model and obtaining explicit owner approval. Estimate assumptions and AWS Pricing Calculator link are in [cost notes](docs/cost/estimate.md).

## CI/CD and infrastructure governance

- `app-ci.yml`: Node 22, npm lockfile install, lint, unit/integration tests, Gitleaks, Docker build, Trivy scan and evidence artifact.
- `terraform-checks.yml`: format, validate, TFLint, Checkov, placeholder static plan and optional Infracost.
- `app-cd.yml`: protected Dev → Test → Prod sequence, GitHub OIDC, SHA immutable image tag and digest, ECR scan, deployment health validation. Production requires a protected GitHub Environment and explicit approval.
- Atlantis plans environment-specific projects and runs TFLint, Checkov and optional Infracost. Since this is a solo project, documentation uses self-review and branch protections and does not claim independent peer approval.

Workflow execution requires GitHub repository/environment settings and AWS bootstrap output role ARNs. See [security controls](docs/security/controls.md) and [Atlantis setup](atlantis/README.md). Never add long-lived AWS keys to GitHub secrets.

## Deployment and rollback

Deployment scripts update a Launch Template to use a digest-pinned image from SSM, start an ASG Instance Refresh with rollback preferences, and validate ALB targets plus `/ready` and `/version`. Previous/stable image parameters support recovery. Rollback changes the application version and does not destroy RDS or other infrastructure. Production deployment requires a GitHub production approval marker. See [deployment runbook](docs/deployment/runbook.md).

These scripts have not been run against AWS; required IAM permissions, SSM paths and ASG configuration must be reviewed against the deployed account before production use.

## Monitoring

Terraform configures application log retention, EC2/ALB/RDS dashboard metrics, alarms for unhealthy targets, ALB 5XX, EC2 CPU and RDS CPU/connections, and an SNS topic. Email subscription confirmation is an operator step. See [monitoring and response guide](docs/deployment/monitoring.md).

## Security

Private RDS subnet placement, segmented security groups, IMDSv2, non-root app container, encrypted database and secret storage, least-privilege scoped deployment roles, OIDC short-lived credentials, immutable ECR tags, image/secret/IaC scanning are represented in code. During initial boot, the EC2 profile can read the RDS master secret to create a restricted app DB role; the remaining host-level risk and a stronger separation option are documented in [security controls](docs/security/controls.md). Terraform state may contain sensitive generated values and must be treated as secret; outputs suppress them.

## Testing and evidence

Run unit checks with Node 22 as above. Docker, PostgreSQL-backed integration tests, security scanners, Terraform hosted workflows, AWS deployment/rollback, alarms and SNS require services not currently available in this execution environment. No results are fabricated. [Results](docs/test-results/results.md) separates passed, skipped, blocked and not-run checks; [failure scenarios](docs/test-results/failure-tests.md) gives safe reproducible procedures.

## Cost and limitations

All environments configured as always-on AWS stacks can incur recurring charges, especially NAT gateways, ALBs and RDS. Review the [illustrative cost model](docs/cost/estimate.md) and AWS Pricing Calculator before any apply. No resource has been provisioned.

For common setup and operations issues, see the [troubleshooting guide](docs/deployment/troubleshooting.md).

Current external integration limitations: direct Docker API access in the restricted session is denied (the Compose suite passed through approved elevated execution; no group membership was changed); no AWS account/IAM role configured; no GitHub Environments or Atlantis webhook/server configured; AWS CLI v1 remains installed; local `main` tracks `origin/master`, and remotes were intentionally left unchanged.

## Faculty demonstration

Follow the [demonstration checklist and viva questions](docs/demo.md). A safe local demo can show unit test output and API behavior; AWS portions should be demonstrated only after estimating cost, applying reviewed plans with approval, and collecting actual screenshots/logs. `docs/screenshots/` is reserved for genuine evidence.

## Progress / next work

1. Run Docker daemon/Compose after socket access is available and execute PostgreSQL integration tests.
2. Complete Terraform init/validate/plan across all roots with exact provider lockfiles.
3. Configure GitHub Environments/branch rules and Atlantis webhook/server only after repository settings and operational approval.
4. Review estimated cost and Terraform plan with the owner before any AWS resource creation.
