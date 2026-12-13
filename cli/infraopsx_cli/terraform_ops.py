"""Terraform command execution and plan summary helpers."""

from __future__ import annotations

from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import subprocess
from typing import Any


@dataclass(frozen=True)
class CommandResult:
    returncode: int
    stdout: str
    stderr: str


def run_command(cmd: list[str], cwd: Path, env: dict[str, str] | None = None, stream: bool = False) -> CommandResult:
    proc_env = (env or os.environ).copy()
    proc_env.setdefault("TF_IN_AUTOMATION", "true")
    if stream:
        proc = subprocess.run(cmd, cwd=str(cwd), env=proc_env)
        return CommandResult(proc.returncode, "", "")
    proc = subprocess.run(cmd, cwd=str(cwd), env=proc_env, capture_output=True, text=True)
    return CommandResult(proc.returncode, proc.stdout, proc.stderr)


def parse_plan_summary(output: str) -> str:
    match = re.search(r"Plan:\s*\d+\s+to add,\s*\d+\s+to change,\s*\d+\s+to destroy\.", output)
    if match:
        return match.group(0)
    if "No changes." in output:
        return "No changes. Your infrastructure matches the configuration."
    return ""


def terraform_fmt_check(repo_root: Path) -> CommandResult:
    return run_command(["terraform", "fmt", "-check", "-recursive", "infrastructure"], cwd=repo_root)


def terraform_validate(tf_dir: Path, env: dict[str, str] | None = None) -> CommandResult:
    return run_command(["terraform", f"-chdir={tf_dir}", "validate", "-no-color"], cwd=tf_dir, env=env)


def terraform_init_bootstrap(tf_dir: Path, env: dict[str, str] | None = None, stream: bool = True) -> CommandResult:
    return run_command(["terraform", f"-chdir={tf_dir}", "init", "-input=false", "-no-color"], cwd=tf_dir, env=env, stream=stream)


def terraform_init_env(tf_dir: Path, backend_hcl: Path, env: dict[str, str] | None = None, stream: bool = True) -> CommandResult:
    return run_command(
        ["terraform", f"-chdir={tf_dir}", "init", f"-backend-config={backend_hcl}", "-input=false", "-no-color"],
        cwd=tf_dir,
        env=env,
        stream=stream,
    )


def terraform_plan(tf_dir: Path, var_file: Path, plan_file: Path, env: dict[str, str] | None = None, destroy: bool = False) -> CommandResult:
    cmd = [
        "terraform",
        f"-chdir={tf_dir}",
        "plan",
        "-input=false",
        "-no-color",
        f"-var-file={var_file}",
        f"-out={plan_file}",
    ]
    if destroy:
        cmd.append("-destroy")
    return run_command(cmd, cwd=tf_dir, env=env, stream=False)


def terraform_apply_plan(tf_dir: Path, plan_file: Path, env: dict[str, str] | None = None) -> CommandResult:
    return run_command(
        ["terraform", f"-chdir={tf_dir}", "apply", "-input=false", "-no-color", str(plan_file)],
        cwd=tf_dir,
        env=env,
        stream=True,
    )


def terraform_destroy(tf_dir: Path, var_file: Path, env: dict[str, str] | None = None) -> CommandResult:
    return run_command(
        ["terraform", f"-chdir={tf_dir}", "destroy", "-auto-approve", "-input=false", "-no-color", f"-var-file={var_file}"],
        cwd=tf_dir,
        env=env,
        stream=True,
    )


def terraform_outputs(tf_dir: Path, env: dict[str, str] | None = None) -> dict[str, Any]:
    res = run_command(["terraform", f"-chdir={tf_dir}", "output", "-json"], cwd=tf_dir, env=env, stream=False)
    if res.returncode != 0 or not res.stdout.strip():
        return {}
    try:
        raw = json.loads(res.stdout)
        return {k: v.get("value") for k, v in raw.items() if isinstance(v, dict)}
    except json.JSONDecodeError:
        return {}


def run_static_plan(repo_root: Path, environment: str) -> CommandResult:
    return run_command(["bash", "scripts/static-terraform-plan.sh", environment], cwd=repo_root, stream=False)
