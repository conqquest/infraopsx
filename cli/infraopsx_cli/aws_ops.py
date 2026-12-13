"""AWS CLI wrappers, identity validation, SCP/error detection, and resource inspection."""

from __future__ import annotations

from dataclasses import dataclass
import json
import os
import subprocess
from typing import Any


@dataclass(frozen=True)
class AwsCallResult:
    ok: bool
    data: Any
    error_kind: str = ""  # "", missing_cli, missing_credentials, sso_expired, scp_denied, access_denied, not_found, unknown
    message: str = ""


def build_aws_env(cfg: dict[str, Any] | None = None) -> dict[str, str]:
    env = os.environ.copy()
    if not cfg:
        return env
    region = cfg.get("project", {}).get("region")
    if region:
        env["AWS_REGION"] = str(region)
        env["AWS_DEFAULT_REGION"] = str(region)
    aws_cfg = cfg.get("aws", {})
    auth_method = aws_cfg.get("auth_method")
    profile = aws_cfg.get("profile")
    if auth_method in ("profile", "sso") and profile:
        env["AWS_PROFILE"] = str(profile)
    elif auth_method == "env":
        env.pop("AWS_PROFILE", None)
    return env


def classify_aws_error(stderr: str) -> str:
    low = stderr.lower()
    if "service control policy" in low or "service_control_policy" in low:
        return "scp_denied"
    if "sso" in low and ("expired" in low or "login" in low or "token" in low):
        return "sso_expired"
    if any(k in low for k in ("unable to locate credentials", "nocredentials", "invalidclienttokenid", "expiredtoken", "could not be found")):
        return "missing_credentials"
    if any(k in low for k in ("nosuchbucket", "nosuchentity", "not found", "404", "repositorynotfoundexception", "dbinstancenotfound")):
        return "not_found"
    if any(k in low for k in ("accessdenied", "unauthorizedoperation", "is not authorized")):
        return "access_denied"
    return "unknown"


def run_aws(args: list[str], env: dict[str, str] | None = None, expect_json: bool = True) -> AwsCallResult:
    cmd = ["aws", *args]
    if expect_json and "--output" not in args:
        cmd.extend(["--output", "json"])
    try:
        proc = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=30)
    except FileNotFoundError:
        return AwsCallResult(False, None, "missing_cli", "AWS CLI ('aws') is not installed or not in PATH.")
    except subprocess.TimeoutExpired:
        return AwsCallResult(False, None, "unknown", "AWS CLI command timed out.")

    if proc.returncode != 0:
        err_text = (proc.stderr or proc.stdout or "").strip()
        return AwsCallResult(False, None, classify_aws_error(err_text), err_text)

    out = proc.stdout.strip()
    if not expect_json:
        return AwsCallResult(True, out)
    if not out:
        return AwsCallResult(True, {})
    try:
        return AwsCallResult(True, json.loads(out))
    except json.JSONDecodeError:
        return AwsCallResult(True, out)


def get_caller_identity(env: dict[str, str] | None = None) -> AwsCallResult:
    return run_aws(["sts", "get-caller-identity"], env=env, expect_json=True)


def list_aws_profiles() -> list[str]:
    try:
        proc = subprocess.run(["aws", "configure", "list-profiles"], capture_output=True, text=True, timeout=10)
        if proc.returncode == 0:
            return [line.strip() for line in proc.stdout.splitlines() if line.strip()]
    except (OSError, subprocess.TimeoutExpired):
        pass
    return []


def lookup_al2023_ami(region: str, env: dict[str, str] | None = None) -> AwsCallResult:
    return run_aws(
        [
            "ssm",
            "get-parameter",
            "--region",
            region,
            "--name",
            "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64",
            "--query",
            "Parameter.Value",
            "--output",
            "text",
        ],
        env=env,
        expect_json=False,
    )


def inspect_s3_bucket(bucket_name: str, env: dict[str, str] | None = None) -> dict[str, Any]:
    head = run_aws(["s3api", "head-bucket", "--bucket", bucket_name], env=env, expect_json=False)
    if not head.ok:
        return {
            "exists": head.error_kind != "not_found",
            "accessible": False,
            "error_kind": head.error_kind,
            "message": head.message,
            "owned_by_infraopsx": False,
            "has_policy": False,
        }
    tags_res = run_aws(["s3api", "get-bucket-tagging", "--bucket", bucket_name], env=env, expect_json=True)
    tags = {}
    if tags_res.ok and isinstance(tags_res.data, dict):
        tags = {t.get("Key"): t.get("Value") for t in tags_res.data.get("TagSet", [])}
    policy_res = run_aws(["s3api", "get-bucket-policy", "--bucket", bucket_name], env=env, expect_json=True)
    return {
        "exists": True,
        "accessible": True,
        "error_kind": "",
        "message": "",
        "tags": tags,
        "owned_by_infraopsx": tags.get("Project") == "InfraOpsX" or tags.get("Name") == "infraopsx-terraform-state",
        "has_policy": policy_res.ok,
    }


def inspect_github_oidc_provider(env: dict[str, str] | None = None) -> dict[str, Any]:
    res = run_aws(["iam", "list-open-id-connect-providers"], env=env, expect_json=True)
    if not res.ok:
        return {"checked": False, "exists": False, "arn": None, "error_kind": res.error_kind, "message": res.message}
    arns = [item.get("Arn", "") for item in res.data.get("OpenIDConnectProviderList", [])]
    matched = next((a for a in arns if a.endswith(":oidc-provider/token.actions.githubusercontent.com")), None)
    return {"checked": True, "exists": matched is not None, "arn": matched, "error_kind": "", "message": ""}


def inspect_iam_role(role_name: str, env: dict[str, str] | None = None) -> AwsCallResult:
    return run_aws(["iam", "get-role", "--role-name", role_name], env=env, expect_json=True)


def inspect_environment_status(env_name: str, region: str, env: dict[str, str] | None = None) -> dict[str, Any]:
    status: dict[str, Any] = {"environment": env_name, "region": region}

    ecr = run_aws(
        ["ecr", "describe-repositories", "--region", region, "--repository-names", f"infraopsx/{env_name}/api"],
        env=env,
        expect_json=True,
    )
    if ecr.ok:
        imgs = run_aws(
            ["ecr", "describe-images", "--region", region, "--repository-name", f"infraopsx/{env_name}/api"],
            env=env,
            expect_json=True,
        )
        details = imgs.data.get("imageDetails", []) if imgs.ok and isinstance(imgs.data, dict) else []
        status["ecr"] = f"present ({len(details)} images)"
    elif ecr.error_kind == "not_found":
        status["ecr"] = "not provisioned"
    else:
        status["ecr"] = f"error ({ecr.error_kind})"

    asg = run_aws(
        ["autoscaling", "describe-auto-scaling-groups", "--region", region, "--auto-scaling-group-names", f"infraopsx-{env_name}-app"],
        env=env,
        expect_json=True,
    )
    if asg.ok and isinstance(asg.data, dict) and asg.data.get("AutoScalingGroups"):
        grp = asg.data["AutoScalingGroups"][0]
        status["asg"] = f"desired={grp.get('DesiredCapacity')} instances={len(grp.get('Instances', []))} lt_v={grp.get('LaunchTemplate', {}).get('Version')}"
    elif asg.ok:
        status["asg"] = "not provisioned"
    else:
        status["asg"] = f"error ({asg.error_kind})"

    alb = run_aws(
        ["elbv2", "describe-load-balancers", "--region", region, "--names", f"infraopsx-{env_name}-alb"],
        env=env,
        expect_json=True,
    )
    if alb.ok and isinstance(alb.data, dict) and alb.data.get("LoadBalancers"):
        lb = alb.data["LoadBalancers"][0]
        status["alb"] = f"{lb.get('State', {}).get('Code', 'unknown')} ({lb.get('DNSName')})"
    elif alb.error_kind == "not_found":
        status["alb"] = "not provisioned"
    else:
        status["alb"] = f"error ({alb.error_kind})"

    rds = run_aws(
        ["rds", "describe-db-instances", "--region", region, "--db-instance-identifier", f"infraopsx-{env_name}-postgres"],
        env=env,
        expect_json=True,
    )
    if rds.ok and isinstance(rds.data, dict) and rds.data.get("DBInstances"):
        db = rds.data["DBInstances"][0]
        status["rds"] = str(db.get("DBInstanceStatus", "unknown"))
    elif rds.error_kind == "not_found":
        status["rds"] = "not provisioned"
    else:
        status["rds"] = f"error ({rds.error_kind})"

    return status
