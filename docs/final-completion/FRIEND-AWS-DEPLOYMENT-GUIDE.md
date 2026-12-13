# InfraOpsX — Friend AWS Deployment & Independent Testing Guide

This guide enables an independent engineer to deploy, test, and tear down **InfraOpsX** in their own fresh AWS account and GitHub repository without using the original author's AWS account or credentials.

> [!CAUTION]
> **Cost & Destructive Action Warning:** AWS resources created in Steps 10–12 incur real hourly charges (especially NAT Gateways, ALBs, RDS, and Public IPv4 addresses). Never commit `.env`, `*.tfvars`, or `backend.hcl` files. Always complete Step 18 cleanup immediately after testing.

---

## 1. AWS Account Prerequisites

1. A **standalone or unrestricted AWS account** (not blocked by an AWS Organizations Service Control Policy denying EC2, RDS, S3, KMS, ECR, or SSM).
2. A **12-digit AWS Account ID** (for example, `111122223333` — replace this placeholder everywhere below with your own account ID).
3. Chosen **AWS Region** (default `ap-south-1` Mumbai, or any region with at least 2 Availability Zones such as `us-east-1`, `eu-west-1`, `ap-southeast-1`).
4. **IAM admin/deployment user or SSO role** for initial local bootstrap & Stage 1 Terraform apply (GitHub Actions will use short-lived OIDC roles—never permanent IAM keys).
5. **AWS Billing Alert / Budget** recommended before starting (for example, a USD 10–20 monthly AWS Budget alert).

---

## 2. Required IAM Permissions

The operator running local Bootstrap (`Step 8`) and Stage 1 Terraform (`Steps 9–12`) needs permissions for:
- **Bootstrap:** `s3:*` (create state & log buckets, policies, lifecycle, versioning, logging), `kms:*` (state CMK), `iam:*` (create GitHub OIDC provider, `infraopsx-github-{dev,test,prod}-deploy` roles and inline policies).
- **Stage 1 Environments:** `ec2:*` (VPC, subnets, IGW, NAT Gateway, EIP, security groups, Launch Template, VPC Flow Logs), `elasticloadbalancing:*` (ALB, Target Group, Listeners), `autoscaling:*`, `rds:*` (PostgreSQL instance, subnet group, parameter group), `ecr:*`, `secretsmanager:*`, `kms:*`, `logs:*`, `cloudwatch:*`, `sns:*`, `iam:*` (`infraopsx-<env>-ec2` and `infraopsx-<env>-vpc-flow-logs` roles/profiles and `AWSServiceRoleForAutoScaling` / `AWSServiceRoleForRDS`).

Once Bootstrap completes, **GitHub Actions CI/CD uses only the least-privilege OIDC roles** created by `infrastructure/bootstrap/main.tf`.

---

## 3. AWS Account Configuration

### 3.1 Verify AWS CLI Identity
- **Where to run:** Local terminal.
- **What it does:** Confirms your AWS CLI v2 profile authenticates to **your** target AWS account and region.
```bash
aws sts get-caller-identity
aws configure get region
```
- **Successful output:** JSON showing your 12-digit `Account` and IAM `Arn`, plus your chosen region (e.g., `ap-south-1`).
- **If it fails:** Run `aws configure` or `aws sso login --profile <name>` and export `AWS_PROFILE`. If you see `explicit deny in a service control policy`, your account is restricted by an Organization SCP—use a clean personal/sandbox account.

### 3.2 Look Up Latest Amazon Linux 2023 AMI ID
- **Where to run:** Local terminal (set `REGION` to your chosen AWS region).
- **What it does:** Fetches the current official AL2023 x86_64 AMI ID for EC2 Launch Templates.
```bash
REGION="ap-south-1"
aws ssm get-parameter \
  --region "$REGION" \
  --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
  --query 'Parameter.Value' --output text
```
- **Successful output:** An AMI ID such as `ami-0xxxxxxxxxxxxxxxx`.
- **If it fails:** Verify `ssm:GetParameter` permissions and region spelling.

---

## 4. Required Software Installation

Install on your workstation:
- **Git** (`>= 2.40`)
- **Node.js 22 LTS** (recommended via `nvm install 22 && nvm use 22`)
- **Docker Engine** & **Docker Compose v2** (`docker info` must succeed)
- **Terraform** (`>= 1.10.0`, tested with `1.16.0`)
- **AWS CLI v2** (`aws --version` should report `aws-cli/2.x`)
- **jq** (`>= 1.6`)

Verify prerequisites:
- **Where to run:** Repository root (`/path/to/infraopsx`).
- **What it does:** Confirms tool versions and local Docker daemon access.
```bash
node -v && npm -v && terraform version && aws --version && docker info --format '{{.ServerVersion}}' && jq --version
```
- **Successful output:** Node `v22.x`, Terraform `>= 1.10.0`, `aws-cli/2.x`, Docker server version, `jq` version.
- **If it fails:** Add your user to the `docker` group (`sudo usermod -aG docker $USER` and re-login) or switch Node via `nvm use 22`.

---

## 5. GitHub Repository Setup

1. Create or fork the repository under your GitHub account (e.g., `<your-github-user>/infraopsx`).
2. Ensure your default branch is **`main`** (all workflows in `.github/workflows/` and `atlantis/repos.yaml.example` trigger on `main`, not `master`).
- **Where to run:** Local repository root.
- **What it does:** Points `origin` to your GitHub repo and pushes `main`.
```bash
git remote set-url origin https://github.com/<your-github-user>/infraopsx.git
git push -u origin main:main
```
- **Successful output:** `Branch 'main' set up to track 'origin/main'`.
- **If it fails:** Authenticate Git (`gh auth login` or SSH key). Ensure GitHub Settings → Branches sets **`main`** as the default branch and deletes any unused `master` branch.
3. Enable branch protection on `main`: require pull requests, require status checks (`API tests and security`, `Terraform dev`, `Terraform test`, `Terraform prod`), and block force pushes.

---

## 6. GitHub Environment Configuration

In GitHub → **Settings → Environments**, create three environments with exact lowercase names:
- **`dev`**
- **`test`**
- **`prod`** (Enable **Required reviewers** and add yourself so Prod deployments pause for manual approval; restrict deployment branches to `main`.)

Add the following **Environment Variables** (NOT Secrets — none of these are secret values, and **never add static AWS access keys**):

| Variable | `dev` | `test` | `prod` |
|---|---|---|---|
| `AWS_ACCOUNT_ID` | Your 12-digit Account ID | Your 12-digit Account ID | Your 12-digit Account ID |
| `AWS_ROLE_ARN` | `arn:aws:iam::<acct>:role/infraopsx-github-dev-deploy` | `arn:aws:iam::<acct>:role/infraopsx-github-test-deploy` | `arn:aws:iam::<acct>:role/infraopsx-github-prod-deploy` |
| `AWS_REGION` | Your region (e.g., `ap-south-1`) | Your region | Your region |
| `DEV_APP_DOMAIN` | Optional custom domain | — | — |
| `TEST_APP_DOMAIN` | — | Optional custom domain | — |
| `PROD_APP_DOMAIN` | — | — | **Required** (e.g., `api.yourdomain.com`) |

Repository-level optional variable (if using Infracost or Atlantis): `TF_STATE_BUCKET` (`<your-state-bucket>`), `INFRACOST_API_KEY` (secret, optional).

---

## 7. OIDC Setup

GitHub OIDC is provisioned automatically by `infrastructure/bootstrap/main.tf` in **Step 8**:
- Creates `aws_iam_openid_connect_provider.github` (`https://token.actions.githubusercontent.com`, audience `sts.amazonaws.com`).
- Creates 3 roles (`infraopsx-github-{dev,test,prod}-deploy`) whose trust policies use strict `StringEquals` matching:
  `token.actions.githubusercontent.com:sub = "repo:<your-github-owner>/<your-github-repo>:environment:<env>"`.
- **If your AWS account already has a GitHub OIDC provider:** Set `create_github_oidc_provider = false` and `existing_github_oidc_provider_arn = "arn:aws:iam::<account-id>:oidc-provider/token.actions.githubusercontent.com"` in `bootstrap.tfvars`.

---

## 8. Bootstrap Commands

> [!WARNING]
> Bootstrap creates a persistent KMS key (~USD 1.00/month) and two versioned S3 buckets (`prevent_destroy = true` on `state`). Review the plan carefully before applying.

### 8.1 Prepare Ignored `bootstrap.tfvars`
- **Where to run:** `infrastructure/bootstrap`
- **What it does:** Creates your ignored variable file with a globally unique state bucket name (`<= 58` chars) and your GitHub owner/repo.
```bash
cd infrastructure/bootstrap
cp bootstrap.tfvars.example bootstrap.tfvars
# Edit bootstrap.tfvars:
#   region            = "ap-south-1"
#   state_bucket_name = "<unique-lowercase-bucket-name>"   # e.g. infraopsx-state-111122223333
#   github_owner      = "<your-github-username-or-org>"
#   github_repo       = "infraopsx"
```

### 8.2 Initialize, Plan, and Apply Bootstrap
- **Where to run:** `infrastructure/bootstrap`
- **What it does:** Initializes local state, generates the exact 24-resource plan, and (after your review) provisions the remote state bucket, logs bucket, KMS key, OIDC provider, and 3 GitHub deploy roles.
```bash
terraform init -input=false
terraform plan -var-file=bootstrap.tfvars -out=bootstrap.tfplan
```
- **Successful output:** `Plan: 24 to add, 0 to change, 0 to destroy.` (23 to add if reusing an existing OIDC provider).
- **If it fails (`BucketAlreadyExists`):** Choose a more unique `state_bucket_name` (`<= 58` chars) and re-run `plan`.

After inspecting `bootstrap.tfplan`, apply and save outputs:
```bash
terraform apply bootstrap.tfplan
terraform output
```
- **Successful output:** Prints `state_bucket_name`, `state_logs_bucket_name`, `state_kms_key_arn`, `github_oidc_provider_arn`, and `github_deploy_role_arns`. Copy `github_deploy_role_arns` into your GitHub Environments (`Step 6`).

---

## 9. Terraform Initialization (Per Environment)

Repeat for each environment you plan to deploy (`dev` first; do not deploy `test` or `prod` until needed).

- **Where to run:** `infrastructure/environments/<env>` (e.g., `infrastructure/environments/dev`).
- **What it does:** Configures the S3 remote backend with native S3 state locking (`use_lockfile = true`) and KMS encryption.
```bash
cd infrastructure/environments/dev
cp backend.hcl.example backend.hcl
# Edit backend.hcl with bootstrap outputs:
#   bucket     = "<state_bucket_name>"
#   region     = "<your-region>"
#   kms_key_id = "<state_kms_key_arn>"

terraform init -backend-config=backend.hcl -input=false
```
- **Successful output:** `Successfully configured the backend "s3"! Terraform has been successfully initialized!`
- **If it fails:** Verify `backend.hcl` bucket name, region, KMS key ARN, and IAM `s3:*` / `kms:*` permissions.

---

## 10. Dev Deployment (Two-Stage Process)

> [!WARNING]
> **Cost Warning:** Running Dev continuously costs **~USD 70–85/month** (~USD 0.10/hour, ~USD 1–3 for a 6-hour demo window). Destroy Dev immediately after testing.

### 10.1 Stage 1 — Provision Dev Infrastructure (`app_image_uri = null`)
- **Where to run:** `infrastructure/environments/dev`
- **What it does:** Provisions VPC, VPC Flow Logs, subnets, NAT Gateway, ALB, ALB access logs bucket, Security Groups, KMS key, RDS PostgreSQL, Secrets Manager, ECR repo, Monitoring/SNS, and an ASG at **0 capacity**.
```bash
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars:
#   app_image_uri     = null
#   ami_id            = "<al2023-ami-from-step-3.2>"
#   aws_account_id    = "<your-12-digit-account-id>"
#   alb_ingress_cidrs = ["<your-public-ip>/32"]   # or ["0.0.0.0/0"] for GitHub Actions runner health checks

terraform plan -var-file=terraform.tfvars -out=dev-stage1.tfplan
```
- **Successful output:** `Plan: 71 to add, 0 to change, 0 to destroy.`
- **If it fails:** Check `aws_account_id` (12 digits), `ami_id` (`ami-...`), and `region`.

Apply Stage 1 after reviewing `dev-stage1.tfplan`:
```bash
terraform apply dev-stage1.tfplan
terraform output
```
- **Successful output:** Apply completes cleanly in ~10–15 minutes (RDS creation takes longest) and outputs `api_url`, `ecr_repository_url`, `autoscaling_group_name`, `launch_template_id`, `application_log_group_name`, `alarm_topic_arn`.

> [!NOTE]
> If `alb_ingress_cidrs` is restricted to your IP `/32`, GitHub Actions runners will not be able to reach `api_url/ready` during CD validation unless you also allow runner traffic or temporarily use `0.0.0.0/0` for demo testing.

### 10.2 Stage 2 — Deploy Application Image to Dev
Either push to `main` on GitHub to trigger `app-cd.yml`, **or** follow **Steps 13 & 15** manually using `scripts/deploy.sh dev <ecr-image-uri@sha256:digest>`.

---

## 11. Test Deployment

> [!WARNING]
> **Cost Warning:** Test adds a second NAT Gateway, ALB, EC2, and RDS (~USD 70–85/month). Deploy Test only when ready to validate multi-environment promotion.

- **Where to run:** `infrastructure/environments/test`
- **What it does:** Initializes isolated state (`infraopsx/test/terraform.tfstate`), provisions Stage 1 Test infrastructure (`71` resources, ASG capacity `0`), then receives Stage 2 deployment after Dev succeeds in `app-cd.yml`.
```bash
cd infrastructure/environments/test
cp backend.hcl.example backend.hcl   # populate bucket, region, kms_key_id
cp terraform.tfvars.example terraform.tfvars   # set app_image_uri = null, ami_id, aws_account_id
terraform init -backend-config=backend.hcl -input=false
terraform plan -var-file=terraform.tfvars -out=test-stage1.tfplan
terraform apply test-stage1.tfplan
```
- **Successful output:** `Apply complete! Resources: 71 added, 0 changed, 0 destroyed.`

---

## 12. Prod Deployment

> [!CAUTION]
> **Cost & Protection Warning:** Prod deploys 2 NAT Gateways, 2 `t3.small` instances, Multi-AZ `db.t4g.small` RDS with deletion protection, and ALB deletion protection (~USD 230–280+/month). **Do not deploy Prod unless explicitly required and funded.**

Prod **requires** a pre-existing ACM certificate ARN (`alb_certificate_arn`) and custom DNS domain (`app_domain`) matching the certificate SAN:
- **Where to run:** `infrastructure/environments/prod`
```bash
cd infrastructure/environments/prod
cp backend.hcl.example backend.hcl   # populate bucket, region, kms_key_id
cp terraform.tfvars.example terraform.tfvars
# Set:
#   app_image_uri       = null
#   ami_id              = "<al2023-ami>"
#   aws_account_id      = "<your-12-digit-account-id>"
#   alb_certificate_arn = "arn:aws:acm:<region>:<acct>:certificate/<uuid>"
#   app_domain          = "api.yourdomain.com"
terraform init -backend-config=backend.hcl -input=false
terraform plan -var-file=terraform.tfvars -out=prod-stage1.tfplan
terraform apply prod-stage1.tfplan
```
- Create a DNS `ALIAS`/`CNAME` record pointing `api.yourdomain.com` to the ALB DNS name (`api_url` / `aws elbv2 describe-load-balancers`) before Stage 2 (`app-cd.yml` `deploy-prod`) validates `https://api.yourdomain.com/ready`.

---

## 13. ECR Image Build and Publishing (Manual Stage 2 Option)

If running Stage 2 manually instead of via `app-cd.yml`:
- **Where to run:** Repository root.
- **What it does:** Runs unit tests, builds the hardened Docker image, scans with Trivy, logs into ECR, pushes an immutable `sha-<git-sha>` tag, and resolves its exact `@sha256:` digest.
```bash
REGION="ap-south-1"
ACCOUNT_ID="<your-12-digit-account-id>"
ENV="dev"
SHA="$(git rev-parse HEAD)"
REPO="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/infraopsx/$ENV/api"

cd application && npm ci && npm run lint && npm run test:unit && cd ..
docker build --pull -t "$REPO:sha-$SHA" ./application
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:latest image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$REPO:sha-$SHA"

aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com"
docker push "$REPO:sha-$SHA"
DIGEST="$(aws ecr describe-images --region "$REGION" --repository-name "infraopsx/$ENV/api" --image-ids "imageTag=sha-$SHA" --query 'imageDetails[0].imageDigest' --output text)"
IMAGE_URI="$REPO@$DIGEST"
echo "$IMAGE_URI"
```
- **Successful output:** `IMAGE_URI` ending in `@sha256:<64-hex-chars>`.
- **If it fails:** If `trivy` exits `1`, update base image or dependencies first; never push a vulnerable or `:latest` image.

Deploy the resolved digest:
```bash
AWS_REGION="$REGION" bash scripts/deploy.sh "$ENV" "$IMAGE_URI"
```
- **Successful output:** Emits JSON event `deployment.completed` with `lt_version=2` and `status=ready`.
- **If it fails:** Inspect `/var/log/infraopsx-bootstrap.log` on the EC2 instance via AWS SSM Session Manager and CloudWatch Log Group `/infraopsx/dev/application`.

---

## 14. Domain and HTTPS Configuration

- **Dev & Test:** Default to HTTP over the ALB DNS name (`http://<alb-dns>`) when `alb_certificate_arn = null`. Optionally configure `alb_certificate_arn`, `app_domain`, and GitHub variable `DEV_APP_DOMAIN`/`TEST_APP_DOMAIN` to enable HTTPS.
- **Prod:** Requires both `alb_certificate_arn` and `app_domain` (plus GitHub variable `PROD_APP_DOMAIN`). `scripts/deploy-common.sh` validates `https://$PROD_APP_DOMAIN/ready` and `/version` with strict TLS verification. If `APP_DOMAIN` is unset in Prod, `deploy.sh` intentionally aborts (`exit 2`) rather than disabling TLS verification (`curl -k` is never used).

---

## 15. Application Testing (Live Dev Verification)

- **Where to run:** Local terminal.
- **What it does:** Verifies `/health`, `/ready`, `/version`, and PostgreSQL-backed CRUD through the live ALB.
```bash
API_URL="$(terraform -chdir=infrastructure/environments/dev output -raw api_url)"
curl -fsS "$API_URL/health" | jq .
curl -fsS "$API_URL/ready" | jq .
curl -fsS "$API_URL/version" | jq .

CREATED="$(curl -fsS -X POST "$API_URL/api/tasks" -H 'content-type: application/json' -d '{"title":"Live AWS verification"}')"
TASK_ID="$(jq -er '.data.id' <<<"$CREATED")"
curl -fsS "$API_URL/api/tasks/$TASK_ID" | jq .
curl -fsS -X PUT "$API_URL/api/tasks/$TASK_ID" -H 'content-type: application/json' -d '{"status":"done"}' | jq .
curl -fsS -X DELETE "$API_URL/api/tasks/$TASK_ID" -i
```
- **Successful output:** `/health` returns `{"status":"ok"}`, `/ready` returns `{"status":"ready","database":"available"}`, `/version` returns `"version":"sha256:..."`, and CRUD returns `201`, `200`, `200`, `204`.
- **If it fails:** Check EC2 target health (`aws elbv2 describe-target-health`), CloudWatch Logs `/infraopsx/dev/application`, and RDS security group rules.

---

## 16. Rollback Testing

Test rollback in **Dev only**:
1. Deploy a second valid image (for example, rebuild after bumping a comment or tag `sha-test2`) so SSM has both `stable-lt-version` and `previous-stable-lt-version`.
2. **Manual rollback test:**
```bash
AWS_REGION="ap-south-1" bash scripts/rollback.sh dev
```
- **Successful output:** Restores the previous Launch Template version, completes ASG Instance Refresh, verifies ALB target health + `/ready` + `/version` match the previous immutable digest, and records `rollback` `succeeded` in SSM `/infraopsx/dev/deployment-history`.
3. **Failure rollback test:** Deploy a deliberately broken ECR image digest (e.g., an image whose `CMD` fails `/ready`) via `scripts/deploy.sh dev <bad-digest>`. Confirm `deploy.sh` exits non-zero, restores the previous stable Launch Template version, keeps RDS intact, and passes `/ready` and `/version` with the prior healthy digest.

---

## 17. AWS Cost Warnings

- **Dev continuous:** ~USD 70–85/month (NAT Gateway ~USD 41 + ALB ~USD 18 + Public IPv4 ~USD 11 + RDS `db.t4g.micro` ~USD 14 + EC2 `t3.micro` ~USD 8 + KMS/Secrets/Logs/EBS ~USD 8).
- **All 3 environments continuous:** ~USD 410–460+/month.
- **Keep costs under USD 5:** Deploy only `bootstrap` + `dev`, run tests in a single 2–6 hour window, and execute Step 18 immediately afterward.

---

## 18. Complete Cleanup Instructions

> [!CAUTION]
> **Destructive Warning:** This permanently deletes all deployed InfraOpsX resources and data.

### 18.1 Tear Down Environment (`dev` / `test` / `prod`)
- **Where to run:** `infrastructure/environments/<env>`
- **What it does:** Empties the ALB access-log bucket (for Prod where `force_destroy = false`), disables deletion protection if tearing down Prod, and destroys all environment AWS resources.
```bash
cd infrastructure/environments/dev
# (For Prod only: first set db_deletion_protection = false and enable_deletion_protection = false, or empty ALB logs bucket)
terraform destroy -var-file=terraform.tfvars
```
- **If RDS final snapshot or Secrets Manager blocks future re-deploys:** Automated `final_snapshot_identifier` has a random suffix, so re-deploys won't collide, but retained RDS snapshots incur small S3 storage costs—delete unneeded snapshots in the AWS RDS Console (`Snapshots`). KMS keys enter a 30-day pending deletion window (no charge once scheduled for deletion).

### 18.2 Tear Down Bootstrap (Optional — Only After All Environments Are Destroyed)
1. Ensure every environment (`dev`, `test`, `prod`) has been destroyed first.
2. Temporarily remove `lifecycle { prevent_destroy = true }` from `aws_s3_bucket.state` in `infrastructure/bootstrap/main.tf` (do not commit that removal).
3. Empty both S3 buckets (including all object versions and delete markers) via AWS Console or script, then run:
```bash
cd infrastructure/bootstrap
terraform destroy -var-file=bootstrap.tfvars
```
- **Successful output:** `Destroy complete! Resources: 24 destroyed.`
