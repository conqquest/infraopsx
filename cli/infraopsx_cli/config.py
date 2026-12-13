"""Configuration loading, validation, and Terraform variable generation."""

from __future__ import annotations

import copy
import os
from pathlib import Path
import re
from typing import Any

from infraopsx_cli.yaml_io import dump_yaml, load_yaml

CONFIG_FILENAME = "infraopsx.yaml"
VALID_AUTH_METHODS = ("profile", "sso", "env", "iam_role")
VALID_ENVIRONMENTS = ("dev", "test", "prod")
FORBIDDEN_SECRET_KEYS = {
    "aws_access_key_id",
    "aws_secret_access_key",
    "aws_session_token",
    "secret_access_key",
    "db_password",
    "password",
    "secret",
    "token",
    "private_key",
}

DEFAULT_CONFIG: dict[str, Any] = {
    "project": {
        "name": "infraopsx",
        "region": "ap-south-1",
        "ami_id": "",
    },
    "aws": {
        "auth_method": "profile",
        "profile": "default",
        "account_id": "",
        "state_bucket": "",
    },
    "github": {
        "owner": "",
        "repository": "infraopsx",
        "default_branch": "main",
    },
    "environments": {
        "dev": {
            "enabled": True,
            "alb_ingress_cidrs": ["0.0.0.0/0"],
            "alarm_email": None,
            "domain": None,
            "certificate_arn": None,
        },
        "test": {
            "enabled": False,
            "alb_ingress_cidrs": ["0.0.0.0/0"],
            "alarm_email": None,
            "domain": None,
            "certificate_arn": None,
        },
        "prod": {
            "enabled": False,
            "alb_ingress_cidrs": ["0.0.0.0/0"],
            "alarm_email": None,
            "domain": None,
            "certificate_arn": None,
        },
    },
    "deployment": {
        "enable_atlantis": False,
        "enable_monitoring": True,
        "create_github_oidc_provider": True,
        "existing_github_oidc_provider_arn": None,
    },
}


def find_repo_root(start: Path | None = None) -> Path:
    current = (start or Path.cwd()).resolve()
    for candidate in (current, *current.parents):
        if (candidate / "infrastructure").is_dir() and (candidate / "scripts").is_dir():
            return candidate
    return Path(__file__).resolve().parents[2]


def _scan_forbidden_keys(node: Any, path: str = "") -> list[str]:
    errors: list[str] = []
    if isinstance(node, dict):
        for key, value in node.items():
            key_lower = str(key).lower()
            full_path = f"{path}.{key}" if path else str(key)
            if key_lower in FORBIDDEN_SECRET_KEYS and value not in (None, ""):
                errors.append(f"Forbidden credential/secret field '{full_path}' must never be stored in {CONFIG_FILENAME}.")
            errors.extend(_scan_forbidden_keys(value, full_path))
    elif isinstance(node, list):
        for idx, item in enumerate(node):
            errors.extend(_scan_forbidden_keys(item, f"{path}[{idx}]"))
    return errors


def load_config(repo_root: Path) -> dict[str, Any]:
    path = repo_root / CONFIG_FILENAME
    if not path.exists():
        raise FileNotFoundError(f"Configuration file not found: {path}. Run './infraopsx configure' first.")
    raw = load_yaml(path.read_text(encoding="utf-8"))
    if not isinstance(raw, dict):
        raise ValueError(f"Invalid {CONFIG_FILENAME}: top-level structure must be a mapping.")
    merged = copy.deepcopy(DEFAULT_CONFIG)
    for section, values in raw.items():
        if section in merged and isinstance(merged[section], dict) and isinstance(values, dict):
            if section == "environments":
                for env_name in VALID_ENVIRONMENTS:
                    if isinstance(values.get(env_name), dict):
                        merged["environments"][env_name].update(values[env_name])
            else:
                merged[section].update(values)
        else:
            merged[section] = values
    return merged


def write_secure_file(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass


def save_config(repo_root: Path, cfg: dict[str, Any]) -> Path:
    path = repo_root / CONFIG_FILENAME
    write_secure_file(path, dump_yaml(cfg))
    return path


def validate_config(cfg: dict[str, Any], require_ami: bool = False) -> list[str]:
    errors = _scan_forbidden_keys(cfg)
    project = cfg.get("project", {})
    aws = cfg.get("aws", {})
    github = cfg.get("github", {})
    envs = cfg.get("environments", {})
    deployment = cfg.get("deployment", {})

    name = str(project.get("name") or "")
    if name != "infraopsx":
        errors.append("project.name must remain 'infraopsx' to match deployment script resource naming.")

    region = str(project.get("region") or "")
    if not re.fullmatch(r"[a-z]{2}-[a-z-]+-\d", region):
        errors.append(f"Invalid project.region '{region}'. Expected an AWS region like ap-south-1 or us-east-1.")

    ami_id = str(project.get("ami_id") or "")
    if ami_id:
        if not re.fullmatch(r"ami-[0-9a-f]{8,17}", ami_id):
            errors.append(f"Invalid project.ami_id '{ami_id}'. Expected format ami-xxxxxxxx.")
    elif require_ami:
        errors.append("project.ami_id is required before generating environment Terraform variables.")

    auth_method = str(aws.get("auth_method") or "")
    if auth_method not in VALID_AUTH_METHODS:
        errors.append(f"aws.auth_method must be one of: {', '.join(VALID_AUTH_METHODS)}.")
    if auth_method in ("profile", "sso") and not aws.get("profile"):
        errors.append(f"aws.profile is required when aws.auth_method is '{auth_method}'.")

    account_id = str(aws.get("account_id") or "")
    if not re.fullmatch(r"\d{12}", account_id):
        errors.append("aws.account_id must be a 12-digit AWS account ID.")

    bucket = str(aws.get("state_bucket") or "")
    if not (3 <= len(bucket) <= 58 and re.fullmatch(r"[a-z0-9][a-z0-9.-]+[a-z0-9]", bucket)):
        errors.append("aws.state_bucket must be 3-58 lowercase DNS-safe characters (so <bucket>-logs fits within 63 chars).")

    owner = str(github.get("owner") or "")
    if not owner or not re.fullmatch(r"[A-Za-z0-9_.-]+", owner) or owner == "your-github-username":
        errors.append("github.owner must be set to your GitHub username or organization.")

    repo = str(github.get("repository") or "")
    if not repo or not re.fullmatch(r"[A-Za-z0-9_.-]+", repo):
        errors.append("github.repository must be a valid GitHub repository name.")

    enabled_any = False
    for env_name in VALID_ENVIRONMENTS:
        env_cfg = envs.get(env_name, {})
        if not isinstance(env_cfg, dict):
            errors.append(f"environments.{env_name} must be a mapping.")
            continue
        if env_cfg.get("enabled"):
            enabled_any = True
        cidrs = env_cfg.get("alb_ingress_cidrs") or []
        if not isinstance(cidrs, list) or not cidrs:
            errors.append(f"environments.{env_name}.alb_ingress_cidrs must be a non-empty list.")
        if env_name == "prod" and env_cfg.get("enabled"):
            domain = str(env_cfg.get("domain") or "")
            cert = str(env_cfg.get("certificate_arn") or "")
            if not domain or not re.fullmatch(r"[a-z0-9.-]+\.[a-z]{2,}", domain):
                errors.append("environments.prod.domain must be a valid DNS hostname when prod is enabled.")
            if not cert or not re.fullmatch(r"arn:aws:acm:[a-z0-9-]+:\d{12}:certificate/[A-Za-z0-9-]+", cert):
                errors.append("environments.prod.certificate_arn must be a valid ACM certificate ARN when prod is enabled.")

    if not enabled_any:
        errors.append("At least one environment (dev, test, or prod) must be enabled.")

    if deployment.get("create_github_oidc_provider") is False:
        oidc_arn = str(deployment.get("existing_github_oidc_provider_arn") or "")
        if not re.fullmatch(r"arn:aws:iam::\d{12}:oidc-provider/token\.actions\.githubusercontent\.com", oidc_arn):
            errors.append("deployment.existing_github_oidc_provider_arn must be provided when create_github_oidc_provider is false.")

    return errors


def _hcl_value(value: Any) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, list):
        return "[" + ", ".join(_hcl_value(v) for v in value) + "]"
    escaped = str(value).replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def _format_tfvars(header: str, pairs: list[tuple[str, Any]]) -> str:
    width = max(len(k) for k, _ in pairs)
    lines = [header]
    lines.extend(f"{k.ljust(width)} = {_hcl_value(v)}" for k, v in pairs)
    return "\n".join(lines) + "\n"


def generate_terraform_files(
    repo_root: Path,
    cfg: dict[str, Any],
    kms_key_arn: str | None = None,
) -> list[Path]:
    """Generate ignored bootstrap.tfvars, environment terraform.tfvars, and backend.hcl files."""
    written: list[Path] = []
    project = cfg["project"]
    aws = cfg["aws"]
    github = cfg["github"]
    deployment = cfg["deployment"]

    bootstrap_pairs: list[tuple[str, Any]] = [
        ("region", project["region"]),
        ("state_bucket_name", aws["state_bucket"]),
        ("github_owner", github["owner"]),
        ("github_repo", github["repository"]),
        ("create_github_oidc_provider", bool(deployment.get("create_github_oidc_provider", True))),
    ]
    if deployment.get("existing_github_oidc_provider_arn"):
        bootstrap_pairs.append(("existing_github_oidc_provider_arn", deployment["existing_github_oidc_provider_arn"]))
    bootstrap_path = repo_root / "infrastructure" / "bootstrap" / "bootstrap.tfvars"
    write_secure_file(bootstrap_path, _format_tfvars("# Generated by infraopsx configure — ignored by Git", bootstrap_pairs))
    written.append(bootstrap_path)

    for env_name in VALID_ENVIRONMENTS:
        env_cfg = cfg["environments"][env_name]
        if not env_cfg.get("enabled"):
            continue
        env_dir = repo_root / "infrastructure" / "environments" / env_name
        tfvars_pairs: list[tuple[str, Any]] = [
            ("region", project["region"]),
            ("app_image_uri", None),
            ("aws_account_id", aws["account_id"]),
            ("alb_ingress_cidrs", env_cfg.get("alb_ingress_cidrs") or ["0.0.0.0/0"]),
            ("alarm_email", env_cfg.get("alarm_email")),
            ("enable_monitoring", bool(deployment.get("enable_monitoring", True))),
        ]
        if project.get("ami_id"):
            tfvars_pairs.append(("ami_id", project["ami_id"]))
        if env_cfg.get("certificate_arn"):
            tfvars_pairs.append(("alb_certificate_arn", env_cfg["certificate_arn"]))
        if env_cfg.get("domain"):
            tfvars_pairs.append(("app_domain", env_cfg["domain"]))

        tfvars_path = env_dir / "terraform.tfvars"
        write_secure_file(tfvars_path, _format_tfvars(f"# Generated by infraopsx configure for {env_name} — ignored by Git", tfvars_pairs))
        written.append(tfvars_path)

        backend_pairs: list[tuple[str, Any]] = [
            ("bucket", aws["state_bucket"]),
            ("region", project["region"]),
        ]
        if kms_key_arn:
            backend_pairs.append(("kms_key_id", kms_key_arn))
        backend_path = env_dir / "backend.hcl"
        write_secure_file(backend_path, _format_tfvars(f"# Generated by infraopsx for {env_name} — ignored by Git", backend_pairs))
        written.append(backend_path)

    return written
