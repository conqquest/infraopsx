"""Implementation of all InfraOpsX CLI subcommands."""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
from typing import Any

from infraopsx_cli import aws_ops, config, platform_info, terraform_ops, ui, wizard

COST_NOTES: dict[str, str] = {
    "bootstrap": "~USD 1.05/month (1 KMS CMK + versioned S3 state & access-log buckets).",
    "dev": "~USD 70-85/month continuous (~USD 1-3 for a 6-hour demo): 1 NAT Gateway (~USD 41), 1 ALB (~USD 18), 3 Public IPv4s (~USD 11), db.t4g.micro (~USD 14), t3.micro (~USD 8), KMS/Secrets/Logs.",
    "test": "~USD 70-85/month continuous: 1 NAT Gateway, 1 ALB, 3 Public IPv4s, db.t4g.micro, t3.micro, KMS/Secrets/Logs.",
    "prod": "~USD 230-280+/month continuous: 2 NAT Gateways (~USD 82), 1 ALB (~USD 18), 4 Public IPv4s (~USD 14.60), Multi-AZ db.t4g.small (~USD 64), 2x t3.small (~USD 33), KMS/Logs/PI.",
}


def _load_and_validate(repo_root: Path, require_ami: bool = False) -> tuple[dict[str, Any], dict[str, str]] | None:
    try:
        cfg = config.load_config(repo_root)
    except (FileNotFoundError, ValueError) as exc:
        ui.err(str(exc))
        return None
    errors = config.validate_config(cfg, require_ami=require_ami)
    if errors:
        ui.err("Configuration validation failed:")
        for e in errors:
            ui.err(f"  - {e}")
        return None
    return cfg, aws_ops.build_aws_env(cfg)


def _print_aws_error_guidance(res: aws_ops.AwsCallResult, profile: str | None) -> None:
    if res.error_kind == "missing_cli":
        ui.err("AWS CLI is not installed. Run './infraopsx setup' for installation steps.")
    elif res.error_kind == "missing_credentials":
        ui.err("AWS credentials are not configured or have expired.")
        ui.info("Configure an AWS profile ('aws configure' or 'aws sso login') or export AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY.")
    elif res.error_kind == "sso_expired":
        ui.err("AWS SSO session has expired.")
        ui.info(f"Refresh your session with: aws sso login --profile {profile or 'default'}")
    elif res.error_kind == "scp_denied":
        ui.err("AWS Organizations Service Control Policy (SCP) explicitly denied this operation.")
        ui.info(f"Details: {res.message}")
        ui.info("Use an unrestricted AWS account or have the Organization administrator update the SCP.")
    elif res.error_kind == "access_denied":
        ui.err("IAM permissions are insufficient for this operation.")
        ui.info(f"Details: {res.message}")
    else:
        ui.err(f"AWS call failed: {res.message}")


def _check_git_branch(repo_root: Path) -> tuple[str, str]:
    try:
        branch = subprocess.run(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd=repo_root, capture_output=True, text=True, timeout=5)
        upstream = subprocess.run(["git", "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], cwd=repo_root, capture_output=True, text=True, timeout=5)
        return branch.stdout.strip() or "unknown", upstream.stdout.strip() or "none"
    except (OSError, subprocess.TimeoutExpired):
        return "unknown", "none"


def cmd_setup(_args: Any, _repo_root: Path) -> int:
    ui.heading("InfraOpsX Prerequisite Check")
    os_name, checks = platform_info.check_prerequisites()
    ui.info(f"Detected platform: {os_name}")

    rows = []
    missing_required = False
    for chk in checks:
        state = "OK" if chk.ok else ("MISSING" if not chk.installed else "WARN")
        if chk.required and not chk.ok:
            missing_required = True
        rows.append([chk.name, "required" if chk.required else "optional", state, chk.version, chk.note])
    ui.table(["Tool", "Requirement", "Status", "Detected", "Notes"], rows)

    hints = [c for c in checks if not c.ok and c.install_hint]
    if hints:
        ui.heading("Installation / Remediation Guidance (No sudo assumed)")
        for chk in hints:
            print(f"  - {chk.name}: {chk.install_hint}")

    if missing_required:
        ui.err("One or more required prerequisites are missing or unhealthy.")
        return 1
    ui.ok("All required prerequisites are available.")
    return 0


def cmd_configure(_args: Any, repo_root: Path) -> int:
    return wizard.run_wizard(repo_root)


def cmd_validate(args: Any, repo_root: Path) -> int:
    ui.heading("Validating InfraOpsX Configuration & AWS Access")
    loaded = _load_and_validate(repo_root, require_ami=False)
    if not loaded:
        return 1
    cfg, aws_env = loaded
    ui.ok(f"Configuration schema valid for project={cfg['project']['name']} region={cfg['project']['region']}.")

    fmt_res = terraform_ops.terraform_fmt_check(repo_root)
    if fmt_res.returncode != 0:
        ui.err("Terraform formatting check failed. Run: terraform fmt -recursive infrastructure")
        return 1
    ui.ok("Terraform formatting check passed.")

    roots = [repo_root / "infrastructure" / "bootstrap"]
    for env_name in config.VALID_ENVIRONMENTS:
        if cfg["environments"][env_name].get("enabled"):
            roots.append(repo_root / "infrastructure" / "environments" / env_name)

    for tf_dir in roots:
        if (tf_dir / ".terraform").is_dir():
            val_res = terraform_ops.terraform_validate(tf_dir, env=aws_env)
            if val_res.returncode != 0:
                ui.err(f"Terraform validate failed in {tf_dir.relative_to(repo_root)}:\n{val_res.stderr or val_res.stdout}")
                return 1
            ui.ok(f"Terraform validated: {tf_dir.relative_to(repo_root)}")
        else:
            ui.warn(f"Skipping offline validate for uninitialized {tf_dir.relative_to(repo_root)} (init runs during bootstrap/plan).")

    if getattr(args, "offline", False):
        ui.info("Offline mode selected; skipping AWS STS check.")
        return 0

    sts = aws_ops.get_caller_identity(env=aws_env)
    if not sts.ok:
        _print_aws_error_guidance(sts, cfg["aws"].get("profile"))
        return 1

    actual_acct = str(sts.data.get("Account") or "")
    expected_acct = str(cfg["aws"]["account_id"])
    if actual_acct != expected_acct:
        ui.err(f"AWS STS account {actual_acct} does not match configured aws.account_id {expected_acct}.")
        return 1
    ui.ok(f"AWS STS identity verified: Account={actual_acct} Arn={sts.data.get('Arn')}")

    # Probe SSM/EC2 read access to surface SCP/permission blocks early
    ami_probe = aws_ops.lookup_al2023_ami(cfg["project"]["region"], env=aws_env)
    if not ami_probe.ok:
        _print_aws_error_guidance(ami_probe, cfg["aws"].get("profile"))
        return 1
    ui.ok(f"AWS SSM read check passed (latest AL2023 AMI: {str(ami_probe.data).strip()}).")
    return 0


def _ensure_bootstrap_safety(cfg: dict[str, Any], aws_env: dict[str, str]) -> tuple[bool, bool]:
    """Returns (ok_to_proceed, existing_infraopsx_bucket)."""
    bucket = cfg["aws"]["state_bucket"]
    bucket_info = aws_ops.inspect_s3_bucket(bucket, env=aws_env)
    if bucket_info["error_kind"] in ("scp_denied", "missing_credentials", "sso_expired"):
        _print_aws_error_guidance(
            aws_ops.AwsCallResult(False, None, bucket_info["error_kind"], bucket_info["message"]),
            cfg["aws"].get("profile"),
        )
        return False, False

    if bucket_info["exists"]:
        if not bucket_info["accessible"]:
            ui.err(f"S3 bucket '{bucket}' already exists in another AWS account or is inaccessible ({bucket_info['error_kind']}).")
            ui.info("Choose a different globally unique aws.state_bucket in infraopsx.yaml.")
            return False, False
        if not bucket_info["owned_by_infraopsx"]:
            ui.err(f"Existing S3 bucket '{bucket}' is NOT tagged as an InfraOpsX state bucket (Project=InfraOpsX).")
            ui.err("Refusing to adopt foreign S3 bucket or overwrite its bucket policy.")
            return False, False
        ui.ok(f"Existing InfraOpsX state bucket detected: {bucket} (has_policy={bucket_info['has_policy']}).")
        return True, True

    oidc_info = aws_ops.inspect_github_oidc_provider(env=aws_env)
    if oidc_info["checked"] and oidc_info["exists"] and cfg["deployment"].get("create_github_oidc_provider", True):
        ui.warn(f"Account already has GitHub OIDC provider ({oidc_info['arn']}).")
        ui.info("Set deployment.create_github_oidc_provider: false and existing_github_oidc_provider_arn in infraopsx.yaml, then re-run configure.")
        return False, False

    return True, False


def cmd_bootstrap(args: Any, repo_root: Path) -> int:
    ui.heading("InfraOpsX AWS Remote State & OIDC Bootstrap")
    loaded = _load_and_validate(repo_root, require_ami=False)
    if not loaded:
        return 1
    cfg, aws_env = loaded

    sts = aws_ops.get_caller_identity(env=aws_env)
    if not sts.ok:
        _print_aws_error_guidance(sts, cfg["aws"].get("profile"))
        return 1
    if str(sts.data.get("Account")) != str(cfg["aws"]["account_id"]):
        ui.err(f"Active STS account {sts.data.get('Account')} != configured {cfg['aws']['account_id']}.")
        return 1

    safe, existing_bucket = _ensure_bootstrap_safety(cfg, aws_env)
    if not safe:
        return 1

    config.generate_terraform_files(repo_root, cfg)
    boot_dir = repo_root / "infrastructure" / "bootstrap"
    tfvars = boot_dir / "bootstrap.tfvars"
    plan_file = boot_dir / "bootstrap.tfplan"

    ui.info(f"Target AWS Account : {cfg['aws']['account_id']}")
    ui.info(f"Target AWS Region  : {cfg['project']['region']}")
    ui.info(f"State Bucket       : {cfg['aws']['state_bucket']}")
    ui.info(f"Estimated Cost     : {COST_NOTES['bootstrap']}")
    if existing_bucket and not (boot_dir / "terraform.tfstate").exists():
        ui.warn("Existing InfraOpsX bucket detected with no local bootstrap terraform.tfstate.")
        ui.info("Recovery procedure if bootstrap was partially completed:")
        print("  1. Import existing resources into bootstrap state (e.g. terraform import aws_s3_bucket.state <bucket>), OR")
        print("  2. Populate backend.hcl with the existing state bucket & KMS ARN and skip bootstrap apply.")
        return 1

    init_res = terraform_ops.terraform_init_bootstrap(boot_dir, env=aws_env, stream=False)
    if init_res.returncode != 0:
        ui.err(f"Bootstrap init failed:\n{init_res.stderr or init_res.stdout}")
        return 1

    plan_res = terraform_ops.terraform_plan(boot_dir, tfvars, plan_file, env=aws_env)
    if plan_res.returncode != 0:
        ui.err(f"Bootstrap plan failed:\n{plan_res.stderr or plan_res.stdout}")
        return 1

    summary = terraform_ops.parse_plan_summary(plan_res.stdout)
    ui.ok(f"Bootstrap plan generated: {summary or 'review output above'}")
    print(plan_res.stdout)

    if getattr(args, "plan_only", False):
        ui.info("Plan-only mode; skipping apply.")
        return 0

    if not getattr(args, "yes", False) and not ui.prompt_yes_no("Apply this bootstrap plan in AWS?", default=False):
        ui.warn("Bootstrap apply cancelled by user.")
        return 0

    apply_res = terraform_ops.terraform_apply_plan(boot_dir, plan_file, env=aws_env)
    if apply_res.returncode != 0:
        ui.err("Bootstrap apply failed. Review errors above; re-running bootstrap after resolving the error is safe (or import partially created resources).")
        return 1

    outputs = terraform_ops.terraform_outputs(boot_dir, env=aws_env)
    kms_arn = outputs.get("state_kms_key_arn")
    config.generate_terraform_files(repo_root, cfg, kms_key_arn=kms_arn)
    ui.ok("Bootstrap complete and environment backend.hcl files updated.")
    if outputs:
        ui.heading("GitHub Environment Variables Required")
        role_arns = outputs.get("github_deploy_role_arns") or {}
        for env_name in config.VALID_ENVIRONMENTS:
            if cfg["environments"][env_name].get("enabled"):
                print(f"  [{env_name}] AWS_ACCOUNT_ID={cfg['aws']['account_id']}  AWS_ROLE_ARN={role_arns.get(env_name, '')}  AWS_REGION={cfg['project']['region']}")
    return 0


def _ensure_env_enabled(cfg: dict[str, Any], env_name: str) -> bool:
    if env_name not in config.VALID_ENVIRONMENTS:
        ui.err(f"Unknown environment '{env_name}'. Must be dev, test, or prod.")
        return False
    if not cfg["environments"][env_name].get("enabled"):
        ui.err(f"Environment '{env_name}' is disabled in {config.CONFIG_FILENAME}. Enable it via './infraopsx configure' first.")
        return False
    return True


def cmd_plan(args: Any, repo_root: Path) -> int:
    env_name = args.environment
    if env_name == "bootstrap":
        if getattr(args, "static", False):
            ui.err("--static is only supported for dev, test, or prod; bootstrap runs locally with S3/IAM inspection.")
            return 2
        args.plan_only = True
        return cmd_bootstrap(args, repo_root)
    if getattr(args, "static", False):
        if env_name not in config.VALID_ENVIRONMENTS:
            ui.err("Environment must be dev, test, or prod.")
            return 2
        ui.heading(f"Static Offline Plan ({env_name})")
        ui.warn("Static plan uses placeholder AWS credentials and -refresh=false; it is NOT an AWS-connected plan.")
        res = terraform_ops.run_static_plan(repo_root, env_name)
        print(res.stdout)
        if res.returncode != 0:
            ui.err(res.stderr)
            return res.returncode
        ui.ok(terraform_ops.parse_plan_summary(res.stdout) or "Static plan completed.")
        return 0

    loaded = _load_and_validate(repo_root, require_ami=True)
    if not loaded:
        return 1
    cfg, aws_env = loaded
    if not _ensure_env_enabled(cfg, env_name):
        return 1

    ui.heading(f"Terraform Plan: {env_name}")
    ui.info(f"AWS Account    : {cfg['aws']['account_id']}")
    ui.info(f"AWS Region     : {cfg['project']['region']}")
    ui.info(f"Estimated Cost : {COST_NOTES[env_name]}")

    sts = aws_ops.get_caller_identity(env=aws_env)
    if not sts.ok:
        _print_aws_error_guidance(sts, cfg["aws"].get("profile"))
        return 1

    env_dir = repo_root / "infrastructure" / "environments" / env_name
    backend_hcl = env_dir / "backend.hcl"
    tfvars = env_dir / "terraform.tfvars"
    if not backend_hcl.exists() or not tfvars.exists():
        config.generate_terraform_files(repo_root, cfg)

    init_res = terraform_ops.terraform_init_env(env_dir, backend_hcl, env=aws_env, stream=False)
    if init_res.returncode != 0:
        ui.err(f"Terraform init failed (has bootstrap been applied?):\n{init_res.stderr or init_res.stdout}")
        return 1

    plan_file = env_dir / f"{env_name}.tfplan"
    plan_res = terraform_ops.terraform_plan(env_dir, tfvars, plan_file, env=aws_env)
    print(plan_res.stdout)
    if plan_res.returncode != 0:
        ui.err(plan_res.stderr)
        return 1
    ui.ok(f"Plan saved to {plan_file.relative_to(repo_root)}: {terraform_ops.parse_plan_summary(plan_res.stdout)}")
    return 0


def cmd_deploy(args: Any, repo_root: Path) -> int:
    env_name = args.environment
    loaded = _load_and_validate(repo_root, require_ami=True)
    if not loaded:
        return 1
    cfg, aws_env = loaded
    if not _ensure_env_enabled(cfg, env_name):
        return 1

    ui.heading(f"InfraOpsX Deploy: {env_name}")
    ui.info(f"AWS Account    : {cfg['aws']['account_id']}")
    ui.info(f"AWS Region     : {cfg['project']['region']}")
    ui.info(f"Environment    : {env_name}")
    ui.warn(f"Cost Guidance  : {COST_NOTES[env_name]}")

    if env_name == "prod":
        ui.warn("PRODUCTION DEPLOYMENT PROTECTION ACTIVE.")
        if not cfg["environments"]["prod"].get("domain") or not cfg["environments"]["prod"].get("certificate_arn"):
            ui.err("Production requires both domain and certificate_arn configured in infraopsx.yaml.")
            return 2
        typed = ui.prompt_text("Type 'DEPLOY infraopsx-prod' to proceed with Production planning", required=True)
        if typed != "DEPLOY infraopsx-prod":
            ui.err("Production confirmation did not match. Aborting.")
            return 1

    sts = aws_ops.get_caller_identity(env=aws_env)
    if not sts.ok:
        _print_aws_error_guidance(sts, cfg["aws"].get("profile"))
        return 1
    if str(sts.data.get("Account")) != str(cfg["aws"]["account_id"]):
        ui.err(f"Active STS account {sts.data.get('Account')} != configured {cfg['aws']['account_id']}.")
        return 1

    # Stage 1: Ensure backend & environment infrastructure plan
    env_dir = repo_root / "infrastructure" / "environments" / env_name
    config.generate_terraform_files(repo_root, cfg)
    backend_hcl = env_dir / "backend.hcl"
    tfvars = env_dir / "terraform.tfvars"
    plan_file = env_dir / f"{env_name}.tfplan"

    init_res = terraform_ops.terraform_init_env(env_dir, backend_hcl, env=aws_env, stream=False)
    if init_res.returncode != 0:
        ui.err(f"Terraform init failed. Run './infraopsx bootstrap' first if remote state bucket does not exist.\n{init_res.stderr or init_res.stdout}")
        return 1

    plan_res = terraform_ops.terraform_plan(env_dir, tfvars, plan_file, env=aws_env)
    print(plan_res.stdout)
    if plan_res.returncode != 0:
        ui.err(plan_res.stderr)
        return 1

    summary = terraform_ops.parse_plan_summary(plan_res.stdout)
    ui.ok(f"Stage 1 Terraform plan summary: {summary}")
    if "0 to add, 0 to change, 0 to destroy" not in summary and "No changes." not in summary:
        if not ui.prompt_yes_no(f"Approve and apply Stage 1 Terraform plan for '{env_name}'?", default=False):
            ui.warn("Deployment aborted before Terraform apply.")
            return 0
        apply_res = terraform_ops.terraform_apply_plan(env_dir, plan_file, env=aws_env)
        if apply_res.returncode != 0:
            ui.err("Stage 1 Terraform apply failed.")
            return 1
        ui.ok(f"Stage 1 infrastructure ready for '{env_name}'.")

    if getattr(args, "infra_only", False):
        ui.info("--infra-only specified; skipping Stage 2 container build/ECR rollout.")
        return 0

    if not ui.prompt_yes_no(f"Build Docker image, push to ECR, and roll out application to '{env_name}'?", default=False):
        ui.info("Skipped Stage 2 rollout. Run './infraopsx deploy' again or push to GitHub 'main' to roll out.")
        return 0

    return _run_stage2_rollout(repo_root, cfg, aws_env, env_name)


def _run_stage2_rollout(repo_root: Path, cfg: dict[str, Any], aws_env: dict[str, str], env_name: str) -> int:
    region = cfg["project"]["region"]
    account_id = cfg["aws"]["account_id"]
    registry_host = f"{account_id}.dkr.ecr.{region}.amazonaws.com"
    ecr_repo = f"infraopsx/{env_name}/api"
    sha_proc = subprocess.run(["git", "rev-parse", "HEAD"], cwd=repo_root, capture_output=True, text=True)
    sha = (sha_proc.stdout.strip() or "manual")[:40]
    image_tag = f"{registry_host}/{ecr_repo}:sha-{sha}"

    ui.info(f"Building immutable image {image_tag}...")
    build = subprocess.run(["docker", "build", "--pull", "--tag", image_tag, "./application"], cwd=repo_root)
    if build.returncode != 0:
        ui.err("Docker build failed.")
        return 1

    if shutil.which("trivy"):
        scan = subprocess.run(
            ["trivy", "image", "--severity", "HIGH,CRITICAL", "--ignore-unfixed", "--exit-code", "1", image_tag],
            cwd=repo_root,
        )
        if scan.returncode != 0:
            ui.err("Trivy found fixable HIGH/CRITICAL vulnerabilities. Aborting ECR push.")
            return 1
    else:
        ui.warn("Local 'trivy' binary not installed; GitHub Actions will enforce Trivy scanning on push.")

    pw = subprocess.run(["aws", "ecr", "get-login-password", "--region", region], env=aws_env, capture_output=True, text=True)
    if pw.returncode != 0:
        ui.err(f"ECR login failed: {pw.stderr}")
        return 1
    login = subprocess.run(["docker", "login", "--username", "AWS", "--password-stdin", registry_host], input=pw.stdout, text=True)
    if login.returncode != 0:
        ui.err("Docker login to ECR failed.")
        return 1

    push = subprocess.run(["docker", "push", image_tag])
    if push.returncode != 0:
        ui.err("Docker push to ECR failed.")
        return 1

    desc = aws_ops.run_aws(
        ["ecr", "describe-images", "--region", region, "--repository-name", ecr_repo, "--image-ids", f"imageTag=sha-{sha}", "--query", "imageDetails[0].imageDigest", "--output", "text"],
        env=aws_env,
        expect_json=False,
    )
    if not desc.ok or not str(desc.data).startswith("sha256:"):
        ui.err("Failed to resolve immutable SHA-256 digest from ECR.")
        return 1
    image_uri = f"{registry_host}/{ecr_repo}@{str(desc.data).strip()}"

    deploy_env = aws_env.copy()
    if cfg["environments"][env_name].get("domain"):
        deploy_env["APP_DOMAIN"] = str(cfg["environments"][env_name]["domain"])
    if env_name == "prod":
        deploy_env["PRODUCTION_DEPLOYMENT_APPROVED"] = "true"

    res = subprocess.run(["bash", "scripts/deploy.sh", env_name, image_uri], cwd=repo_root, env=deploy_env)
    return res.returncode


def cmd_rollback(args: Any, repo_root: Path) -> int:
    env_name = args.environment
    loaded = _load_and_validate(repo_root, require_ami=False)
    if not loaded:
        return 1
    cfg, aws_env = loaded
    if not _ensure_env_enabled(cfg, env_name):
        return 1

    if env_name == "prod":
        typed = ui.prompt_text("Type 'ROLLBACK infraopsx-prod' to confirm Production rollback", required=True)
        if typed != "ROLLBACK infraopsx-prod":
            ui.err("Production rollback aborted.")
            return 1

    rb_env = aws_env.copy()
    if cfg["environments"][env_name].get("domain"):
        rb_env["APP_DOMAIN"] = str(cfg["environments"][env_name]["domain"])
    if env_name == "prod":
        rb_env["PRODUCTION_DEPLOYMENT_APPROVED"] = "true"

    cmd = ["bash", "scripts/rollback.sh", env_name]
    if getattr(args, "target", None):
        cmd.append(args.target)
    res = subprocess.run(cmd, cwd=repo_root, env=rb_env)
    return res.returncode


def cmd_status(_args: Any, repo_root: Path) -> int:
    ui.heading("InfraOpsX Platform Status")
    branch, upstream = _check_git_branch(repo_root)
    ui.info(f"Git branch: {branch} (upstream: {upstream})")
    if branch == "main" and upstream == "origin/master":
        ui.warn("Git branch mismatch: local 'main' tracks 'origin/master'; workflows require 'main'.")

    loaded = _load_and_validate(repo_root, require_ami=False)
    if not loaded:
        return 1
    cfg, aws_env = loaded
    region = cfg["project"]["region"]

    ui.info(f"Configured AWS Account: {cfg['aws']['account_id']} | Region: {region} | State Bucket: {cfg['aws']['state_bucket']}")
    ui.info(f"GitHub Repo: {cfg['github']['owner']}/{cfg['github']['repository']} | Atlantis: {cfg['deployment']['enable_atlantis']} | Monitoring: {cfg['deployment']['enable_monitoring']}")

    sts = aws_ops.get_caller_identity(env=aws_env)
    if not sts.ok:
        _print_aws_error_guidance(sts, cfg["aws"].get("profile"))
        return 1
    ui.ok(f"Live AWS STS: Account={sts.data.get('Account')} Arn={sts.data.get('Arn')}")

    bucket_info = aws_ops.inspect_s3_bucket(cfg["aws"]["state_bucket"], env=aws_env)
    ui.info(f"Bootstrap state bucket '{cfg['aws']['state_bucket']}': exists={bucket_info['exists']} accessible={bucket_info['accessible']}")

    rows = []
    for env_name in config.VALID_ENVIRONMENTS:
        if not cfg["environments"][env_name].get("enabled"):
            rows.append([env_name, "disabled", "-", "-", "-", "-"])
            continue
        st = aws_ops.inspect_environment_status(env_name, region, env=aws_env)
        rows.append([env_name, "enabled", st["ecr"], st["asg"], st["alb"], st["rds"]])
    ui.table(["Env", "Config", "ECR", "ASG", "ALB", "RDS"], rows)
    return 0


def cmd_destroy(args: Any, repo_root: Path) -> int:
    env_name = args.environment
    loaded = _load_and_validate(repo_root, require_ami=True)
    if not loaded:
        return 1
    cfg, aws_env = loaded
    if not _ensure_env_enabled(cfg, env_name):
        return 1

    ui.heading(f"DESTROY Infrastructure: {env_name}")
    ui.warn(f"This will permanently destroy VPC, EC2, ALB, ECR, and RDS PostgreSQL for '{env_name}' in account {cfg['aws']['account_id']} ({cfg['project']['region']}).")

    if env_name == "prod":
        ui.err("PRODUCTION DESTROY PROTECTION:")
        ui.info("Prod RDS deletion_protection and ALB enable_deletion_protection are enabled by default in Terraform.")
        typed = ui.prompt_text("Type 'DESTROY infraopsx-prod' to confirm", required=True)
        if typed != "DESTROY infraopsx-prod":
            ui.err("Confirmation mismatch. Destroy cancelled.")
            return 1
    else:
        if not ui.prompt_yes_no(f"Destroy '{env_name}' environment in AWS account {cfg['aws']['account_id']}?", default=False):
            ui.warn("Destroy cancelled.")
            return 0

    sts = aws_ops.get_caller_identity(env=aws_env)
    if not sts.ok:
        _print_aws_error_guidance(sts, cfg["aws"].get("profile"))
        return 1

    env_dir = repo_root / "infrastructure" / "environments" / env_name
    backend_hcl = env_dir / "backend.hcl"
    tfvars = env_dir / "terraform.tfvars"
    init_res = terraform_ops.terraform_init_env(env_dir, backend_hcl, env=aws_env, stream=False)
    if init_res.returncode != 0:
        ui.err(f"Terraform init failed:\n{init_res.stderr or init_res.stdout}")
        return 1

    destroy_plan = env_dir / f"{env_name}-destroy.tfplan"
    plan_res = terraform_ops.terraform_plan(env_dir, tfvars, destroy_plan, env=aws_env, destroy=True)
    print(plan_res.stdout)
    if plan_res.returncode != 0:
        ui.err(plan_res.stderr)
        return 1

    if not ui.prompt_yes_no("Execute the destroy plan shown above?", default=False):
        ui.warn("Destroy cancelled after plan review.")
        return 0

    res = terraform_ops.terraform_destroy(env_dir, tfvars, env=aws_env)
    if res.returncode != 0:
        ui.err("Terraform destroy failed. Check RDS deletion protection, non-empty S3/ECR resources, or AWS SCP/IAM permissions.")
        return 1
    ui.ok(f"Environment '{env_name}' destroyed.")
    return 0


def cmd_doctor(_args: Any, repo_root: Path) -> int:
    ui.heading("InfraOpsX Diagnostics (doctor)")
    issues = 0

    os_name, checks = platform_info.check_prerequisites()
    ui.info(f"OS: {os_name}")
    for chk in checks:
        if chk.required and not chk.ok:
            issues += 1
            ui.err(f"{chk.name}: {chk.note or 'missing'} -> {chk.install_hint}")
        elif not chk.ok:
            ui.warn(f"{chk.name}: {chk.note}")
        else:
            ui.ok(f"{chk.name}: {chk.version}")

    branch, upstream = _check_git_branch(repo_root)
    if branch == "main" and upstream == "origin/master":
        issues += 1
        ui.warn("Git mismatch: local 'main' tracks 'origin/master'. GitHub Actions & Atlantis expect 'origin/main'.")
    else:
        ui.ok(f"Git branch: {branch} -> {upstream}")

    if not (repo_root / config.CONFIG_FILENAME).exists():
        issues += 1
        ui.warn(f"{config.CONFIG_FILENAME} not found. Run './infraopsx configure'.")
        return 1

    loaded = _load_and_validate(repo_root, require_ami=False)
    if not loaded:
        return 1
    cfg, aws_env = loaded
    ui.ok(f"{config.CONFIG_FILENAME} schema is valid.")

    sts = aws_ops.get_caller_identity(env=aws_env)
    if not sts.ok:
        issues += 1
        _print_aws_error_guidance(sts, cfg["aws"].get("profile"))
    else:
        ui.ok(f"AWS STS reachable: Account={sts.data.get('Account')}")
        ami_probe = aws_ops.lookup_al2023_ami(cfg["project"]["region"], env=aws_env)
        if not ami_probe.ok:
            issues += 1
            _print_aws_error_guidance(ami_probe, cfg["aws"].get("profile"))
        else:
            ui.ok(f"AWS SSM/Region access OK ({cfg['project']['region']}).")

    if not cfg["deployment"].get("enable_atlantis", False):
        ui.info("Atlantis is disabled in infraopsx.yaml (CLI + GitHub Actions only mode).")

    if issues:
        ui.warn(f"Doctor finished with {issues} issue(s) requiring attention.")
        return 1
    ui.ok("All diagnostic checks passed.")
    return 0
