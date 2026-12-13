# Terraform bootstrap, backend and recovery

## Compatibility decision

Terraform 1.16.0 supports the S3 backend `use_lockfile = true` option. HashiCorp documents S3 native locking and marks DynamoDB locking deprecated. The project therefore uses native S3 lock objects and does not create a DynamoDB table. This must be kept in step with the minimum Terraform version (`>= 1.10.0`) declared in configuration.

References: [Terraform S3 backend and locking](https://developer.hashicorp.com/terraform/language/backend/s3) and [Terraform backend initialization](https://developer.hashicorp.com/terraform/cli/commands/init).

## Bootstrap sequence (not executed)

1. Choose a globally unique lowercase S3 bucket name and copy `infrastructure/bootstrap/bootstrap.tfvars.example` to the ignored `bootstrap.tfvars`.
2. Set the exact `github_repository` value; never widen the trust policy to `*`.
3. Review the bootstrap plan and monthly cost. Bootstrap creates one S3 bucket, its security controls, a GitHub OIDC provider, and three scoped deploy roles.
4. After explicit approval, a human runs `terraform init`, `terraform plan`, inspects the plan, and separately approves `terraform apply` in `infrastructure/bootstrap`.
5. Copy the output bucket name into each environment's ignored `backend.hcl` and terraform variables. Configure role ARNs/account IDs as GitHub Environment variables.
6. Initialize each environment from its own directory: `terraform init -backend-config=backend.hcl`. Keys are fixed to `infraopsx/dev/terraform.tfstate`, `infraopsx/test/terraform.tfstate`, and `infraopsx/prod/terraform.tfstate`.

Bootstrap itself begins with local state. After the bucket is created, that state can be migrated with an explicitly reviewed `terraform init -migrate-state` after adding a backend block to bootstrap. The example deliberately leaves bootstrap state local until an operator chooses and documents that migration; do not place credentials in backend config.

## IAM for backend access

Grant only `s3:ListBucket` for the relevant state prefix; `s3:GetObject` and `s3:PutObject` on the state object; and `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on that state's `.tflock` object. Terraform does not need `DeleteObject` on the state object. Do not give the application deployment roles access to Terraform state.

## Recovery

1. Stop concurrent Terraform runs for that environment.
2. Inspect S3 object versions and identify the last known-good state version using timestamps and the associated reviewed plan/change record.
3. Download the selected version to a secure operator workstation; never publish it as a build artifact.
4. Preserve the current state version before recovery. Restore/copy the selected version to the exact environment state key with S3 versioning, then run `terraform state list` and a read-only `terraform plan` with refresh.
5. If an S3 lock object remains after a crashed run, confirm there is no active Terraform process, inspect the lock metadata, then use `terraform force-unlock <LOCK_ID>` from the matching environment root. Never manually delete a lock while a run may still be active.

No concurrent-locking or recovery exercise has been run because the backend bucket and AWS access are not configured.
