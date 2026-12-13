# InfraOpsX architecture

## Platform overview

```mermaid
flowchart LR
  Dev[Developer] --> PR[GitHub pull request]
  PR --> AC[Application CI: Jest, Gitleaks, Docker, Trivy]
  PR --> TC[Terraform CI: fmt, validate, TFLint, Checkov, plan, cost]
  PR --> AT[Atlantis plan]
  AT -->|review and mergeable PR| TF[Terraform apply from reviewed plan]
  TF --> AWS[AWS ap-south-1]
  Main[Merge to main] --> CD[GitHub Actions CD with OIDC]
  CD --> ECR[Environment ECR repository]
  CD --> ASG[ASG Instance Refresh]
  ASG --> ALB[Application Load Balancer]
  ALB --> API[Node.js API instances]
  API --> RDS[(Private RDS PostgreSQL)]
  AWS --> CW[CloudWatch logs, metrics, alarms]
  CW --> SNS[SNS notifications]
```

## Three-tier AWS network

```mermaid
flowchart TB
  Internet((Internet)) --> ALB[Public ALB in two public subnets]
  subgraph VPC[Environment VPC, ap-south-1]
    IGW[Internet Gateway]
    ALB --> App[EC2 Auto Scaling Group in private app subnets]
    App --> DB[(RDS PostgreSQL in isolated database subnets)]
    App --> NAT[NAT Gateway for image and service egress]
    NAT --> IGW
    ALB --> IGW
    App --> SM[Secrets Manager through NAT]
    App --> ECR[ECR image pull through NAT]
  end
  App --> Logs[CloudWatch Logs]
  Logs --> Alarms[CloudWatch alarms and dashboard]
  Alarms --> Topic[SNS topic]
```

The ALB is the only public application entry. EC2 instances have no public addresses. RDS has no public route or public endpoint. Security groups allow ALB-to-app on port 3000 and app-to-RDS on 5432. Production requires a pre-existing ACM certificate ARN and matching `app_domain`; Dev and Test may use HTTP for short-lived demonstrations. Regions and AZs default to `ap-south-1` (`ap-south-1a`, `ap-south-1b`) and are configurable per environment.

## Terraform and state layout

```mermaid
flowchart LR
  Bootstrap[infrastructure/bootstrap, separate local state] --> Bucket[KMS-encrypted versioned S3 state bucket + access logs]
  Bucket --> Dev[infrastructure/environments/dev, dev key and lock]
  Bucket --> Test[infrastructure/environments/test, test key and lock]
  Bucket --> Prod[infrastructure/environments/prod, prod key and lock]
  Dev --> Modules[Shared network, security, compute, database, registry, monitoring modules]
  Test --> Modules
  Prod --> Modules
```

Terraform 1.16 uses S3 backend native lockfiles (`use_lockfile = true`). The lock object is the state key with `.tflock` appended. Versioning allows state recovery. Stage 1 (`app_image_uri = null`) provisions infrastructure with `min_size = 0`, `desired_capacity = 0` so ECR exists before Stage 2 publishes the first image. See [state and bootstrap procedures](../deployment/terraform-state.md).

## Application deployment and recovery

```mermaid
sequenceDiagram
  participant G as GitHub main
  participant A as Actions using OIDC
  participant E as ECR
  participant L as Launch Template / ASG
  participant H as ALB health checks
  participant S as SSM deployment history
  G->>A: push on main
  A->>A: test, gitleaks, build, trivy
  A->>E: push sha-<commit> tag
  E-->>A: immutable sha256 digest
  A->>L: create Launch Template version with embedded digest
  A->>L: scale from 0 (Stage 2) or start Instance Refresh (AutoRollback)
  L->>H: launch/replace instances and check /ready
  H-->>A: validate /ready and /version digest (strict HTTPS in prod)
  alt rollout fails
    A->>L: scale back to 0 (initial) or restore previous stable LT version
    L->>H: validate previous LT digest recovery
    A->>S: record failed/rolled-back event
  else rollout succeeds
    A->>S: record stable LT version, digest, and history
  end
```

The instance bootstrap downloads the AWS RDS global CA bundle (`global-bundle.pem`), retrieves credentials from Secrets Manager using its instance role, provisions the restricted database login, runs migrations, pulls the exact ECR image digest embedded in its Launch Template `UserData` (no mutable runtime SSM pointer), and runs the application as a non-root user. The metadata hop limit is one so a container cannot use the EC2 role through IMDS.
