# Atlantis operation

## What it does

Atlantis receives GitHub pull-request webhooks and runs Terraform in the matching environment root. Each environment is a separate project, backend key and AWS state. Plans run TFLint and Checkov before `terraform plan`; Infracost runs when `INFRACOST_API_KEY` is configured. Apply uses only the saved pull-request plan.

## Server prerequisites

Run Atlantis as a private service with persistent storage and TLS termination. The service needs Terraform 1.16.0, AWS CLI v2, TFLint, Checkov, Infracost, Git, and access to GitHub plus AWS APIs. Do not expose the server directly to the public internet. Restrict inbound access to GitHub webhook delivery and administrators, verify the webhook HMAC signature, and use a dedicated GitHub App or narrowly scoped webhook credential. Keep webhook secrets and GitHub app private keys in the server's secret store; never put them in this repository.

Provide the server with an instance/task role able to assume the environment-specific Terraform roles and read/write only the three InfraOpsX state keys and lock objects. Do not mount a developer's `~/.aws` directory into the server. Set `TF_STATE_BUCKET` and `INFRACOST_API_KEY` in the server's protected runtime configuration. The backend bucket must be bootstrapped first.

Every project requires non-secret Terraform inputs `TF_VAR_aws_account_id`, `TF_VAR_ami_id`, `TF_VAR_app_image_uri`, and `TF_VAR_alb_certificate_arn` for Prod. Supply the right image digest and AMI per environment through a protected deployment system or an ignored environment-specific tfvars file on the runner. Never put passwords or secret values in Atlantis environment variables, plans, comments or repository files.

## GitHub setup

1. Install a GitHub App or webhook for `conqquest/infraopsx` with pull-request read/write and commit-status permissions only as required by Atlantis.
2. Add a webhook pointing to the TLS-protected Atlantis endpoint, select `pull_request` and `issue_comment` events, and configure the same secret on the server.
3. Configure `--repo-allowlist=github.com/conqquest/infraopsx` and load `atlantis/repos.yaml` as server-side repo policy. Copy the example and keep it in server config, not as a credentials file.
4. Set `main` as the protected default branch. Require the Terraform checks and application CI checks, block force pushes, and require a pull request. Enable the production GitHub Environment and require a deployment approval before the CD job can start.
5. Open a pull request. Atlantis posts a plan; inspect resource replacements, network exposure, and cost estimate. After checks pass and the pull request is mergeable, run `/atlantis apply -p dev` or the matching project explicitly.

Atlantis's built-in `approved` gate means approval by someone other than the pull-request author. This is a solo project, so this configuration uses `mergeable` and required CI checks; it does not claim independent peer review. The sole owner must perform and record a self-review before asking Atlantis to apply. Protect Prod separately with the GitHub Environment approval gate. Configure the environment to permit a deliberate owner self-approval if the platform's settings support it; do not treat it as peer approval.

## Pull-request state safety

Atlantis runs the Dev, Test and Prod plans as separate projects. It never auto-merges. Terraform uses the S3 backend's native lockfile (`use_lockfile = true`) and distinct keys. The plan/apply hash protects against applying a stale plan. A plan that changes after review must be generated and reviewed again.

The example is configuration only. No Atlantis server, webhook, GitHub Environment, AWS role, backend bucket, or AWS resource has been created or connected in this implementation session.
