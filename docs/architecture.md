# InfraOpsX - System Architecture

## Official Project Title

Automated Multi-Environment AWS Infrastructure Provisioning
and DevSecOps Platform using Terraform and Atlantis.

## 1. Problem Statement

Manual cloud infrastructure provisioning leads to
configuration inconsistencies, conflicting infrastructure
changes, security risks and unreliable deployments.

InfraOpsX addresses these problems through modular
Infrastructure as Code, remote state management,
state locking, pull-request-based infrastructure planning,
automated CI/CD and centralized monitoring.

## 2. Infrastructure Automation Architecture

```mermaid
flowchart TD
    A[Developers] --> B[GitHub Repository]

    B --> C[Atlantis Server]
    B --> D[GitHub Actions]

    C --> E[Automated Static Terraform Plan]
    E --> F[PR Feedback and Project Lock]

    D --> G[Terraform Validation]
    D --> H[Security and Compliance Checks]

    I[Authorized Terraform Operator] --> J[AWS STS]
    J --> K[Terraform Execution IAM Role]
    K --> L[Terraform Modules]

    L --> M[Network Module]
    L --> N[Compute Module]
    L --> O[Database Module]
    L --> P[Security Module]
    L --> Q[Monitoring Module]
    L --> R[Platform and Registry Modules]

    L --> S[S3 Remote State]
    L --> T[DynamoDB State Locking]

    L --> U[Dev - Deployed]
    L --> V[Test - Configured]
    L --> W[Prod - Configured]
```

## 3. AWS Three-Tier Architecture

```mermaid
flowchart TD
    USER[Application Users]

    subgraph AWS["AWS Cloud - Mumbai Region"]

        subgraph VPC["Amazon VPC"]

            subgraph PUBLIC["Public Tier - Two Availability Zones"]
                ALB[Application Load Balancer]
                NAT[NAT Gateway]
                IGW[Internet Gateway]
            end

            subgraph APP["Private Application Tier"]
                ASG[EC2 Auto Scaling Group]

                subgraph AZA["Availability Zone A"]
                    EC2A[Application Subnet A]
                end

                subgraph AZB["Availability Zone B"]
                    EC2B[Application Subnet B]
                end

                ASG --> EC2A
                ASG --> EC2B
            end

            subgraph DATABASE["Isolated Database Tier"]
                RDS[Amazon RDS PostgreSQL]
            end

            IGW --> ALB
            ALB --> EC2A
            ALB --> EC2B

            EC2A -->|Port 5432| RDS
            EC2B -->|Port 5432| RDS

            EC2A --> NAT
            EC2B --> NAT
            NAT --> IGW
        end

        ECR[Amazon ECR]
        SM[AWS Secrets Manager]
        KMS[AWS KMS]
        SSM[AWS Systems Manager]
        CW[Amazon CloudWatch]
        SNS[Amazon SNS]

        ECR --> ASG
        ASG --> SM
        ASG --> SSM

        KMS -. Encryption .-> RDS
        KMS -. Encryption .-> ASG

        ASG --> CW
        ALB --> CW
        RDS --> CW
        VPC --> CW

        CW --> SNS
    end

    USER --> IGW
    SNS --> EMAIL[Email Notifications]
```

The application subnets span two Availability Zones.
The Dev environment normally maintains one application
instance to minimize academic project costs.

## 4. Application CI/CD Architecture

```mermaid
flowchart TD
    A[Developer Pushes Code] --> B[GitHub Main Branch]

    B --> C[Application CI]
    C --> D[Linting]
    D --> E[Unit and Integration Tests]
    E --> F[Gitleaks Secret Scanning]
    F --> G[Docker Image Build]
    G --> H[Trivy Vulnerability Scanning]

    H --> I{CI Successful?}

    I -->|No| J[Block Deployment]
    I -->|Yes| K[Application CD]

    K --> L[AWS OIDC Authentication]
    L --> M[Temporary IAM Credentials]
    M --> N[Push Image to Amazon ECR]
    N --> O[Resolve Image Digest]
    O --> P[Create Launch Template Version]
    P --> Q[ASG Rolling Instance Refresh]
    Q --> R[ALB Health Validation]

    R -->|Healthy| S[Successful Deployment]
    R -->|Failure| T[Rollback Handling]

    S --> U[CloudWatch Monitoring]
    T --> U
    U --> V[SNS Notifications]
```

## 5. Terraform Remote State Architecture

```mermaid
flowchart TD
    A[Developer A] --> T[Terraform]
    B[Developer B] --> T

    T --> IAM[Terraform Execution IAM Role]

    IAM --> L[DynamoDB Lock Table]
    IAM --> S[S3 Versioned State Bucket]

    L --> C{Lock Available?}

    C -->|Yes| D[Acquire State Lock]
    C -->|No| E[Reject Concurrent Operation]

    D --> F[Terraform Operation]
    F --> G[Update Remote State]
    G --> H[Release State Lock]

    S --> DEV[Dev State]
    S --> TEST[Test State]
    S --> PROD[Prod State]
```

### Environment State Isolation

| Environment | State Key |
|---|---|
| Dev | infraopsx/dev/terraform.tfstate |
| Test | infraopsx/test/terraform.tfstate |
| Prod | infraopsx/prod/terraform.tfstate |

### State Locking Configuration

- Amazon S3 remote backend
- S3 bucket versioning enabled
- Native S3 state locking enabled
- DynamoDB table: infraopsx-tf-locks
- Partition key: LockID
- Partition key type: String
- DynamoDB on-demand billing

DynamoDB locking is retained alongside native S3 locking
to satisfy the academic UC02 requirements despite its
deprecation in Terraform.

## 6. Security Architecture

| Security Mechanism | Purpose |
|---|---|
| IAM Execution Role | Role-based Terraform provisioning |
| GitHub OIDC | Temporary CI/CD authentication |
| AWS KMS | Resource encryption |
| Secrets Manager | Secure database credentials |
| Security Groups | Network traffic restrictions |
| Private Subnets | Application tier isolation |
| Isolated Subnets | Database tier protection |
| Gitleaks | Secret detection |
| Trivy | Container vulnerability scanning |
| Checkov | Infrastructure security scanning |

## 7. Monitoring and Reliability

| Component | Purpose |
|---|---|
| CloudWatch Logs | Centralized application logs |
| VPC Flow Logs | Network traffic visibility |
| CloudWatch Dashboard | Centralized metric visualization |
| CloudWatch Alarms | Infrastructure health monitoring |
| SNS | Email notifications |
| ALB Health Checks | Application readiness validation |
| Auto Scaling Group | Instance lifecycle management |
| Instance Refresh | Rolling application deployment |
| Rollback | Recovery to a previous stable version |

### Configured CloudWatch Alarms

1. ALB HTTP 5XX errors
2. Application target HTTP 5XX errors
3. EC2 Auto Scaling CPU utilization
4. RDS CPU utilization
5. RDS database connections
6. Unhealthy application targets

## 8. AWS Well-Architected Framework

| Pillar | Implementation |
|---|---|
| Operational Excellence | Terraform, Atlantis, CI/CD and monitoring |
| Security | IAM, OIDC, KMS, Secrets Manager and security scanning |
| Reliability | ALB, Auto Scaling, state locking and rollback |
| Performance Efficiency | Load balancing and configurable compute |
| Cost Optimization | Right-sized Dev resources and environment controls |
| Sustainability | Resource optimization and infrastructure cleanup |

## 9. Architecture Trade-offs and Limitations

- Dev is deployed on AWS.
- Test and Prod are configured but not provisioned.
- Dev normally runs one application instance to reduce cost.
- Atlantis automated static PR planning is verified.
- Live Atlantis infrastructure apply is not demonstrated.
- Terraform uses temporary STS role credentials.
- The Terraform execution policy has broad regional
  permissions and requires further least-privilege refinement.
- Dev uses HTTP for academic demonstration.
- Production requires verified HTTPS and TLS configuration.
- Manual application rollback has been verified.
- Automatic rollback configuration exists but has not been
  independently demonstrated.
- DynamoDB backend integration is configured, while concurrent
  lock conflict evidence must be retained for evaluation.
- The Terraform execution role and SNS email subscription
  were configured separately from Terraform.
- The application is an academic demonstration workload
  and is not intended to store sensitive production data.

