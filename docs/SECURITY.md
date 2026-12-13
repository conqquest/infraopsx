# InfraOpsX Security Architecture

## Identity & Access Management
- **No permanent AWS keys in GitHub:** GitHub Actions authenticates exclusively via OIDC (`aws-actions/configure-aws-credentials`) to environment-specific roles (`infraopsx-github-{dev,test,prod}-deploy`) bound to `repo:<owner>/<repo>:environment:<env>`.
- **No credentials in repo config:** `infraopsx.yaml`, `*.tfvars`, `backend.hcl`, and `.env` are gitignored, generated with `0600` permissions, and actively validated against secret keys.
- **EC2 runtime least privilege:** EC2 instance role (`infraopsx-<env>-ec2`) accesses only its environment ECR repo, Secrets Manager database secrets, KMS decrypt, and CloudWatch log group—no mutable SSM runtime image pointers are used.

## Network & Database Isolation
- **Public tier:** Application Load Balancer only (`drop_invalid_header_fields = true`, `map_public_ip_on_launch = false` on public subnets, ALB access logging to S3).
- **Private app tier:** EC2 Auto Scaling Group in private subnets (`alb` SG -> `app` SG port `3000` only; IMDSv2 enforced with `http_put_response_hop_limit = 1`; KMS-encrypted gp3 EBS root volumes).
- **Isolated database tier:** Private RDS PostgreSQL (`publicly_accessible = false`, no IGW/NAT route, `app` SG -> `database` SG port `5432` only, KMS CMK storage encryption, `rds.force_ssl = 1`, DDL/slow-query logging).
- **VPC observability & default SG:** Default VPC security group restricts all ingress/egress; VPC Flow Logs (`REJECT`) capture denied traffic in KMS-encrypted CloudWatch logs.

## Container & Application Security
- Multi-stage `node:22-alpine` container upgrades OS packages (`apk upgrade --no-cache`), strips unused runtime `npm`/`yarn`/`corepack` binaries, runs as UID `10001`, and operates locally/on EC2 with `--read-only`, `--cap-drop ALL`, and `no-new-privileges`.
- Express API enforces Helmet headers, `32kb` JSON limits, strict UUID/Zod validation, parameterized SQL (`$1..$n`), secret-redacted Pino logging, and RDS global CA verification (`global-bundle.pem`).

## Automated Scanning
- **Gitleaks** (secrets), **Trivy** (container HIGH/CRITICAL), **Checkov** (Terraform IaC, `soft_fail: false`), **TFLint**, and **npm audit** (`0` advisories). See [docs/security/controls.md](security/controls.md) and [docs/audit/pre-deployment-audit.md](audit/pre-deployment-audit.md) for the scoped Checkov exception register.
