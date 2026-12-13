# InfraOpsX

**InfraOpsX — Automated Multi-Environment AWS Infrastructure Provisioning and DevSecOps Platform using Terraform, Atlantis and GitHub Actions**

InfraOpsX is a solo-developed academic project for building and demonstrating a production-inspired AWS platform with isolated Dev, Test and Prod environments in `ap-south-1` (Mumbai). The platform will combine a Node.js task API, container delivery, Terraform infrastructure, CI/CD, security checks, deployment rollback, monitoring and cost controls.

## Project status

| Phase | Scope | Status |
|---|---|---|
| A | Environment setup and requirements | Complete with follow-up: Node 22 configured; Docker daemon access remains unavailable; AWS CLI v2 migration plan documented |
| B | Express task API and tests | Not started |
| C | Docker image and Compose stack | Not started |
| D–F | AWS infrastructure, remote state and ECR | Not started; no AWS resources provisioned |
| G–K | CI/CD, Atlantis, security, deployment and monitoring | Not started |
| L–M | Verification evidence and demonstration documentation | Not started |

See [environment setup and Phase A evidence](docs/environment-setup.md) for requirements, observed versions, limitations and the migration plan.

## Development principles

- Keep all application and infrastructure work in this repository.
- Do not put credentials in source code, configuration files or CI variables; AWS authentication will be designed around short-lived credentials.
- Keep Dev, Test and Prod state and configuration isolated.
- Run checks and record their actual output before claiming a component works.
- Require an explicit review of Terraform plans and cost estimates before provisioning AWS resources.
- Require explicit approval before destroying AWS resources or pushing/committing project changes.

## Planned platform

The application is a PostgreSQL-backed REST API. The target AWS design uses an Application Load Balancer, EC2 Auto Scaling Groups, private RDS PostgreSQL, a versioned S3 Terraform backend with locking, ECR, CloudWatch and SNS. GitHub Actions will run application and infrastructure checks; Atlantis will provide pull-request-based Terraform plans and guarded applies.

No AWS credentials have been configured and no AWS resources have been created.
