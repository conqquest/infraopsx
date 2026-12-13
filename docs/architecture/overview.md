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

The ALB is the only public application entry. EC2 instances have no public addresses. RDS has no public route or public endpoint. Security groups allow ALB-to-app on port 3000 and app-to-RDS on 5432. Production requires a pre-existing ACM certificate ARN; Dev and Test may use HTTP for short-lived demonstrations.

## Terraform and state layout

```mermaid
flowchart LR
  Bootstrap[infrastructure/bootstrap, separate local state] --> Bucket[Versioned encrypted private S3 state bucket]
  Bucket --> Dev[infrastructure/environments/dev, dev key and lock]
  Bucket --> Test[infrastructure/environments/test, test key and lock]
  Bucket --> Prod[infrastructure/environments/prod, prod key and lock]
  Dev --> Modules[Shared network, security, compute, database, registry, monitoring modules]
  Test --> Modules
  Prod --> Modules
```

Terraform 1.16 uses S3 backend native lockfiles (`use_lockfile = true`). The lock object is the state key with `.tflock` appended. Versioning allows state recovery. See [state and bootstrap procedures](../deployment/terraform-state.md).

## Application deployment and recovery

```mermaid
sequenceDiagram
  participant G as GitHub main
  participant A as Actions using OIDC
  participant E as ECR
  participant S as SSM image parameter
  participant L as Launch Template / ASG
  participant H as ALB health checks
  G->>A: push on main
  A->>A: test, build, scan
  A->>E: push sha-<commit> tag
  E-->>A: image digest
  A->>S: record target digest
  A->>L: create launch template version
  A->>L: start Instance Refresh with auto rollback
  L->>H: replace instances and check /ready
  H-->>A: validate /ready and /version digest
  alt rollout fails
    A->>S: restore previous stable digest
    A->>L: create rollback launch template version and refresh
    L->>H: validate recovery
  else rollout succeeds
    A->>S: advance stable and previous-stable markers
  end
```

The instance bootstrap retrieves credentials from Secrets Manager using its instance role. It provisions the restricted database login, runs migrations, fetches an ECR image by digest, and runs the application as a non-root user. The metadata hop limit is one so a container cannot use the EC2 role through IMDS.
