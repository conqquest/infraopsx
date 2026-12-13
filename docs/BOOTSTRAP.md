# InfraOpsX Remote State & OIDC Bootstrap

`infrastructure/bootstrap/` provisions the shared foundational resources once per AWS account:

- **S3 State Bucket (`aws_s3_bucket.state`):** Versioning enabled, KMS CMK encryption (`aws_kms_key.state`), server access logging, 90-day noncurrent version expiry lifecycle, `BucketOwnerEnforced`, Public Access Block, and TLS-only bucket policy. Uses Terraform's native S3 lockfile (`use_lockfile = true`; no DynamoDB table required).
- **S3 State Logs Bucket (`aws_s3_bucket.state_logs`):** `<state_bucket_name>-logs` with versioning, `AES256`, 30-day expiry lifecycle, Public Access Block, and S3 log-delivery policy.
- **GitHub OIDC Identity Provider:** `token.actions.githubusercontent.com` (skippable via `create_github_oidc_provider = false` if the AWS account already has one).
- **Three Scoped IAM Deployment Roles:** `infraopsx-github-{dev,test,prod}-deploy`, restricted via `StringEquals` on `sub = "repo:<owner>/<repo>:environment:<env>"`, scoped to each environment's ECR repository, deployment-tracking SSM parameters, ASG, Launch Templates, and `iam:PassRole` for `infraopsx-<env>-ec2`.

## Safe Bootstrap Workflow

```bash
./infraopsx configure
./infraopsx bootstrap --plan-only   # Inspect plan first (~USD 1.05/month)
./infraopsx bootstrap               # Re-plans and prompts before apply
```

## Safety Checks Built Into `./infraopsx bootstrap`

1. Inspects `aws.state_bucket` before planning. If a bucket already exists without `Project=InfraOpsX` / `Name=infraopsx-terraform-state` tags (or belongs to another account), the CLI **aborts** rather than adopting a foreign bucket or overwriting its policy.
2. Checks for an existing GitHub OIDC provider (`token.actions.githubusercontent.com`) and warns if `create_github_oidc_provider` is `true`.
3. Checks AWS STS identity and SCP restrictions before applying.

## Recovery From Partially Completed Bootstrap

If `bootstrap` fails mid-apply (for example, S3 buckets were created before an IAM quota or permission error):
1. Fix the underlying IAM/naming issue.
2. Import already-created resources into `infrastructure/bootstrap`:
   ```bash
   terraform -chdir=infrastructure/bootstrap import -var-file=bootstrap.tfvars aws_s3_bucket.state <bucket-name>
   terraform -chdir=infrastructure/bootstrap import -var-file=bootstrap.tfvars aws_s3_bucket.state_logs <bucket-name>-logs
   ```
3. Re-run `./infraopsx bootstrap` to reconcile remaining resources cleanly.
4. For state-lock recovery in `dev`/`test`/`prod`, see [docs/deployment/terraform-state.md](deployment/terraform-state.md).
