"""Interactive configuration wizard for InfraOpsX."""

from __future__ import annotations

import copy
from pathlib import Path
from typing import Any

from infraopsx_cli import aws_ops, config, ui


def run_wizard(repo_root: Path) -> int:
    ui.heading("InfraOpsX Configuration Wizard")
    ui.info("Credentials and AWS secret access keys are NEVER collected or stored in infraopsx.yaml.")

    existing: dict[str, Any] = copy.deepcopy(config.DEFAULT_CONFIG)
    if (repo_root / config.CONFIG_FILENAME).exists():
        try:
            existing = config.load_config(repo_root)
            ui.info(f"Loaded existing {config.CONFIG_FILENAME} defaults.")
        except (OSError, ValueError) as exc:
            ui.warn(f"Could not reuse existing config ({exc}); starting from defaults.")

    region = ui.prompt_text("AWS region", default=str(existing["project"]["region"]), required=True)
    auth_method = ui.prompt_choice(
        "AWS authentication method",
        config.VALID_AUTH_METHODS,
        default=str(existing["aws"].get("auth_method") or "profile"),
    )

    profile: str | None = None
    if auth_method in ("profile", "sso"):
        profiles = aws_ops.list_aws_profiles()
        if profiles:
            ui.info(f"Detected AWS CLI profiles: {', '.join(profiles)}")
        profile = ui.prompt_text("AWS CLI profile name", default=str(existing["aws"].get("profile") or "default"), required=True)

    probe_cfg: dict[str, Any] = {
        "project": {"region": region},
        "aws": {"auth_method": auth_method, "profile": profile},
    }
    aws_env = aws_ops.build_aws_env(probe_cfg)
    sts = aws_ops.get_caller_identity(env=aws_env)

    detected_account = ""
    if sts.ok and isinstance(sts.data, dict):
        detected_account = str(sts.data.get("Account") or "")
        ui.ok(f"Verified AWS STS identity: Account={detected_account} Arn={sts.data.get('Arn')}")
    else:
        ui.warn(f"Could not verify AWS STS identity automatically ({sts.error_kind or 'unavailable'}): {sts.message}")
        if sts.error_kind == "sso_expired":
            ui.info(f"Run: aws sso login --profile {profile}")

    default_account = detected_account or str(existing["aws"].get("account_id") or "")
    while True:
        account_id = ui.prompt_text("12-digit AWS account ID", default=default_account, required=True)
        if account_id.isdigit() and len(account_id) == 12:
            if detected_account and account_id != detected_account:
                ui.err(f"Entered account ID {account_id} does not match active STS account {detected_account}.")
                if not ui.prompt_yes_no("Use active STS account ID instead?", default=True):
                    continue
                account_id = detected_account
            break
        ui.err("AWS account ID must be exactly 12 digits.")

    default_bucket = str(existing["aws"].get("state_bucket") or f"infraopsx-tf-state-{account_id}-{region}")[:58]
    state_bucket = ui.prompt_text("Terraform remote state S3 bucket name (3-58 lowercase chars)", default=default_bucket, required=True)

    github_owner = ui.prompt_text(
        "GitHub username or organization",
        default=str(existing["github"].get("owner") or "") or None,
        required=True,
    )
    github_repo = ui.prompt_text(
        "GitHub repository name",
        default=str(existing["github"].get("repository") or "infraopsx"),
        required=True,
    )

    # Optional AL2023 AMI resolution
    ami_default = str(existing["project"].get("ami_id") or "")
    if sts.ok:
        ami_res = aws_ops.lookup_al2023_ami(region, env=aws_env)
        if ami_res.ok and isinstance(ami_res.data, str) and ami_res.data.startswith("ami-"):
            ami_default = ami_res.data.strip()
            ui.ok(f"Resolved latest AL2023 AMI in {region}: {ami_default}")
        elif ami_res.error_kind == "scp_denied":
            ui.warn("SSM AMI lookup blocked by an AWS Organizations Service Control Policy (SCP).")
    ami_id = ui.prompt_text("Amazon Linux 2023 AMI ID (leave blank to fill later)", default=ami_default, required=False)

    # Check existing GitHub OIDC provider if IAM access allows
    create_oidc = bool(existing["deployment"].get("create_github_oidc_provider", True))
    existing_oidc_arn = existing["deployment"].get("existing_github_oidc_provider_arn")
    if sts.ok:
        oidc_info = aws_ops.inspect_github_oidc_provider(env=aws_env)
        if oidc_info["checked"] and oidc_info["exists"]:
            ui.info(f"Existing GitHub OIDC provider detected: {oidc_info['arn']}")
            if ui.prompt_yes_no("Reuse existing GitHub OIDC provider instead of creating a new one?", default=True):
                create_oidc = False
                existing_oidc_arn = oidc_info["arn"]

    envs: dict[str, dict[str, Any]] = {}
    for env_name in config.VALID_ENVIRONMENTS:
        prev_env = existing["environments"][env_name]
        enabled = ui.prompt_yes_no(f"Enable '{env_name}' environment?", default=bool(prev_env.get("enabled", env_name == "dev")))
        ingress_default = ",".join(prev_env.get("alb_ingress_cidrs") or ["0.0.0.0/0"])
        alarm_email = prev_env.get("alarm_email")
        domain = prev_env.get("domain")
        cert_arn = prev_env.get("certificate_arn")
        if enabled:
            ingress_raw = ui.prompt_text(f"Allowed ALB ingress CIDRs for {env_name} (comma-separated)", default=ingress_default, required=True)
            cidrs = [c.strip() for c in ingress_raw.split(",") if c.strip()]
            email_raw = ui.prompt_text(f"SNS alarm email for {env_name} (optional)", default=alarm_email or "", required=False)
            alarm_email = email_raw or None
            if env_name == "prod":
                domain = ui.prompt_text("Production custom HTTPS domain (must match ACM cert SAN)", default=domain or "api.example.com", required=True)
                cert_arn = ui.prompt_text("Production ACM certificate ARN", default=cert_arn or "", required=True)
            else:
                if ui.prompt_yes_no(f"Configure custom HTTPS domain for {env_name}?", default=bool(domain)):
                    domain = ui.prompt_text(f"{env_name} custom HTTPS domain", default=domain or "", required=True)
                    cert_arn = ui.prompt_text(f"{env_name} ACM certificate ARN", default=cert_arn or "", required=True)
        else:
            cidrs = prev_env.get("alb_ingress_cidrs") or ["0.0.0.0/0"]

        envs[env_name] = {
            "enabled": enabled,
            "alb_ingress_cidrs": cidrs,
            "alarm_email": alarm_email,
            "domain": domain,
            "certificate_arn": cert_arn,
        }

    enable_atlantis = ui.prompt_yes_no("Enable Atlantis PR Terraform workflow guidance?", default=bool(existing["deployment"].get("enable_atlantis", False)))
    enable_monitoring = ui.prompt_yes_no("Enable CloudWatch dashboard, alarms, and SNS?", default=bool(existing["deployment"].get("enable_monitoring", True)))

    cfg: dict[str, Any] = {
        "project": {"name": "infraopsx", "region": region, "ami_id": ami_id},
        "aws": {
            "auth_method": auth_method,
            "profile": profile,
            "account_id": account_id,
            "state_bucket": state_bucket,
        },
        "github": {"owner": github_owner, "repository": github_repo, "default_branch": "main"},
        "environments": envs,
        "deployment": {
            "enable_atlantis": enable_atlantis,
            "enable_monitoring": enable_monitoring,
            "create_github_oidc_provider": create_oidc,
            "existing_github_oidc_provider_arn": existing_oidc_arn,
        },
    }

    errors = config.validate_config(cfg, require_ami=False)
    if errors:
        ui.err("Configuration validation failed:")
        for msg in errors:
            ui.err(f"  - {msg}")
        return 1

    saved_path = config.save_config(repo_root, cfg)
    generated = config.generate_terraform_files(repo_root, cfg)
    ui.ok(f"Saved configuration (0600): {saved_path}")
    for path in generated:
        ui.ok(f"Generated Terraform file (0600): {path.relative_to(repo_root)}")

    ui.heading("Next Steps")
    print("  1. ./infraopsx validate")
    print("  2. ./infraopsx bootstrap   (creates S3 state bucket, KMS key, and GitHub OIDC roles)")
    print("  3. ./infraopsx plan dev")
    print("  4. ./infraopsx deploy dev")
    return 0
