"""Argument parser and entrypoint for the InfraOpsX CLI."""

from __future__ import annotations

import argparse
from typing import Sequence

from infraopsx_cli import __version__, commands, config


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="infraopsx",
        description="InfraOpsX — Universal multi-environment AWS provisioning and DevSecOps CLI",
    )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")

    sub = parser.add_subparsers(dest="command", required=True, metavar="<command>")

    p_setup = sub.add_parser("setup", help="Detect OS and verify/explain required tools")
    p_setup.set_defaults(func=commands.cmd_setup)

    p_conf = sub.add_parser("configure", help="Interactive configuration wizard (writes infraopsx.yaml & tfvars)")
    p_conf.set_defaults(func=commands.cmd_configure)

    p_val = sub.add_parser("validate", help="Validate configuration, Terraform syntax, and AWS identity")
    p_val.add_argument("--offline", action="store_true", help="Skip live AWS STS and SSM checks")
    p_val.set_defaults(func=commands.cmd_validate)

    p_boot = sub.add_parser("bootstrap", help="Plan and safely apply S3 state bucket, KMS, and GitHub OIDC roles")
    p_boot.add_argument("--plan-only", action="store_true", help="Generate and display bootstrap plan without applying")
    p_boot.add_argument("--yes", action="store_true", help="Skip interactive apply confirmation (use after reviewing plan)")
    p_boot.set_defaults(func=commands.cmd_bootstrap)

    p_plan = sub.add_parser("plan", help="Generate Terraform plan for bootstrap, dev, test, or prod")
    p_plan.add_argument("environment", choices=("bootstrap", *config.VALID_ENVIRONMENTS), help="Target stack or environment")
    p_plan.add_argument("--static", action="store_true", help="Run offline no-refresh static plan using example inputs")
    p_plan.set_defaults(func=commands.cmd_plan)

    p_dep = sub.add_parser("deploy", help="Deploy infrastructure and application image to dev, test, or prod")
    p_dep.add_argument("environment", choices=config.VALID_ENVIRONMENTS, help="Target environment")
    p_dep.add_argument("--infra-only", action="store_true", help="Run Stage 1 infrastructure apply only")
    p_dep.set_defaults(func=commands.cmd_deploy)

    p_rb = sub.add_parser("rollback", help="Roll back application Launch Template version in dev, test, or prod")
    p_rb.add_argument("environment", choices=config.VALID_ENVIRONMENTS, help="Target environment")
    p_rb.add_argument("target", nargs="?", help="Optional Launch Template version number or immutable ECR digest")
    p_rb.set_defaults(func=commands.cmd_rollback)

    p_stat = sub.add_parser("status", help="Display configuration, Git, AWS identity, and environment status")
    p_stat.set_defaults(func=commands.cmd_status)

    p_des = sub.add_parser("destroy", help="Destroy dev, test, or prod infrastructure with safeguards")
    p_des.add_argument("environment", choices=config.VALID_ENVIRONMENTS, help="Target environment")
    p_des.set_defaults(func=commands.cmd_destroy)

    p_doc = sub.add_parser("doctor", help="Diagnose local OS, Git, Docker, config, and AWS SCP/IAM issues")
    p_doc.set_defaults(func=commands.cmd_doctor)

    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    repo_root = config.find_repo_root()
    try:
        return int(args.func(args, repo_root))
    except KeyboardInterrupt:
        print("\nInterrupted.")
        return 130
