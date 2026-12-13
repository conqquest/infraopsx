"""Automated test suite for the InfraOpsX universal CLI."""

from __future__ import annotations

from contextlib import redirect_stderr, redirect_stdout
import io
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
CLI_DIR = REPO_ROOT / "cli"
if str(CLI_DIR) not in sys.path:
    sys.path.insert(0, str(CLI_DIR))

from infraopsx_cli import aws_ops, cli, commands, config, platform_info, terraform_ops, yaml_io  # noqa: E402


def _make_sample_config(**overrides) -> dict:
    cfg = {
        "project": {"name": "infraopsx", "region": "ap-south-1", "ami_id": "ami-0123456789abcdef0"},
        "aws": {
            "auth_method": "profile",
            "profile": "dev-profile",
            "account_id": "111122223333",
            "state_bucket": "infraopsx-state-111122223333",
        },
        "github": {"owner": "friend-org", "repository": "infraopsx", "default_branch": "main"},
        "environments": {
            "dev": {"enabled": True, "alb_ingress_cidrs": ["0.0.0.0/0"], "alarm_email": None, "domain": None, "certificate_arn": None},
            "test": {"enabled": False, "alb_ingress_cidrs": ["0.0.0.0/0"], "alarm_email": None, "domain": None, "certificate_arn": None},
            "prod": {
                "enabled": False,
                "alb_ingress_cidrs": ["0.0.0.0/0"],
                "alarm_email": None,
                "domain": "api.example.com",
                "certificate_arn": "arn:aws:acm:ap-south-1:111122223333:certificate/12345678-1234-1234-1234-1234567890ab",
            },
        },
        "deployment": {
            "enable_atlantis": False,
            "enable_monitoring": True,
            "create_github_oidc_provider": True,
            "existing_github_oidc_provider_arn": None,
        },
    }
    for k, v in overrides.items():
        cfg[k] = v
    return cfg


class TempRepoTestCase(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="infraopsx-cli-test-"))
        (self.tmp / "infrastructure" / "bootstrap").mkdir(parents=True)
        for env in ("dev", "test", "prod"):
            (self.tmp / "infrastructure" / "environments" / env).mkdir(parents=True)
        (self.tmp / "scripts").mkdir(parents=True)

    def tearDown(self) -> None:
        shutil.rmtree(self.tmp, ignore_errors=True)

    def _run_cli(self, argv: list[str]) -> tuple[int, str, str]:
        out = io.StringIO()
        err = io.StringIO()
        with mock.patch.object(config, "find_repo_root", return_value=self.tmp):
            with redirect_stdout(out), redirect_stderr(err):
                code = cli.main(argv)
        return code, out.getvalue(), err.getvalue()


class TestYamlAndConfigValidation(TempRepoTestCase):
    def test_fallback_yaml_roundtrip(self) -> None:
        sample = _make_sample_config()
        dumped = yaml_io._fallback_dump(sample)
        parsed = yaml_io._fallback_load(dumped)
        self.assertEqual(parsed["project"]["region"], "ap-south-1")
        self.assertEqual(parsed["aws"]["account_id"], "111122223333")
        self.assertEqual(parsed["environments"]["dev"]["enabled"], True)
        self.assertEqual(parsed["environments"]["dev"]["alb_ingress_cidrs"], ["0.0.0.0/0"])

    def test_valid_config_and_secret_rejection(self) -> None:
        cfg = _make_sample_config()
        self.assertEqual(config.validate_config(cfg, require_ami=True), [])

        bad_secret = _make_sample_config()
        bad_secret["aws"]["aws_secret_access_key"] = "wJalrXUtnFEMI/K7MDENG/bPxRfiCY"
        errs = config.validate_config(bad_secret)
        self.assertTrue(any("Forbidden credential/secret" in e for e in errs))

    def test_config_validation_catches_invalid_fields(self) -> None:
        cfg = _make_sample_config()
        cfg["aws"]["account_id"] = "abc"
        cfg["aws"]["state_bucket"] = "x" * 60
        cfg["project"]["region"] = "invalid-region"
        cfg["github"]["owner"] = "your-github-username"
        cfg["environments"]["prod"]["enabled"] = True
        cfg["environments"]["prod"]["domain"] = ""
        cfg["environments"]["prod"]["certificate_arn"] = "bad-arn"
        errs = config.validate_config(cfg, require_ami=True)
        self.assertGreaterEqual(len(errs), 6)

    def test_generate_terraform_files_creates_0600_only_enabled_envs(self) -> None:
        cfg = _make_sample_config()
        config.save_config(self.tmp, cfg)
        files = config.generate_terraform_files(self.tmp, cfg, kms_key_arn="arn:aws:kms:ap-south-1:111122223333:key/abc")
        self.assertTrue((self.tmp / "infrastructure" / "bootstrap" / "bootstrap.tfvars").exists())
        self.assertTrue((self.tmp / "infrastructure" / "environments" / "dev" / "terraform.tfvars").exists())
        self.assertTrue((self.tmp / "infrastructure" / "environments" / "dev" / "backend.hcl").exists())
        self.assertFalse((self.tmp / "infrastructure" / "environments" / "test" / "terraform.tfvars").exists())
        self.assertFalse((self.tmp / "infrastructure" / "environments" / "prod" / "terraform.tfvars").exists())
        mode = stat.S_IMODE(os.stat(files[0]).st_mode)
        self.assertEqual(mode, 0o600)
        dev_vars = (self.tmp / "infrastructure" / "environments" / "dev" / "terraform.tfvars").read_text(encoding="utf-8")
        self.assertIn("app_image_uri     = null", dev_vars)
        self.assertIn('aws_account_id    = "111122223333"', dev_vars)


class TestWizardAndSetup(TempRepoTestCase):
    def test_help_and_setup(self) -> None:
        with self.assertRaises(SystemExit) as ctx:
            cli.main(["--help"])
        self.assertEqual(ctx.exception.code, 0)

        sample_checks = [
            platform_info.ToolCheck("python3", True, True, "3.14.10", True),
            platform_info.ToolCheck("terraform", True, True, "Terraform v1.16.0", True),
            platform_info.ToolCheck("git", True, True, "git 2.56.1", True),
            platform_info.ToolCheck("aws", True, True, "aws-cli/2.17.0", True),
            platform_info.ToolCheck("docker", True, True, "29.10.1", True),
            platform_info.ToolCheck("jq", True, True, "jq-1.8", True),
        ]
        with mock.patch.object(platform_info, "check_prerequisites", return_value=("arch", sample_checks)):
            code, out, _ = self._run_cli(["setup"])
        self.assertEqual(code, 0)
        self.assertIn("Detected platform: arch", out)

    def test_configure_wizard_generates_config_and_tfvars(self) -> None:
        inputs = iter([
            "us-east-1",        # region
            "profile",          # auth_method
            "friend-profile",   # profile
            "444455556666",     # account_id
            "friend-state-4444",# state bucket
            "friend-github",    # github owner
            "infraopsx",        # github repo
            "",                 # accept resolved ami
            "y",                # enable dev
            "0.0.0.0/0",        # dev cidrs
            "",                 # dev alarm email
            "n",                # dev custom domain
            "n",                # enable test
            "n",                # enable prod
            "n",                # atlantis
            "y",                # monitoring
        ])
        with (
            mock.patch("builtins.input", side_effect=lambda _p="": next(inputs)),
            mock.patch.object(aws_ops, "list_aws_profiles", return_value=["friend-profile"]),
            mock.patch.object(aws_ops, "get_caller_identity", return_value=aws_ops.AwsCallResult(True, {"Account": "444455556666", "Arn": "arn:aws:iam::444455556666:user/dev"})),
            mock.patch.object(aws_ops, "lookup_al2023_ami", return_value=aws_ops.AwsCallResult(True, "ami-0abcdef1234567890")),
            mock.patch.object(aws_ops, "inspect_github_oidc_provider", return_value={"checked": True, "exists": False, "arn": None}),
        ):
            code, out, _ = self._run_cli(["configure"])
        self.assertEqual(code, 0)
        self.assertIn("Saved configuration (0600)", out)
        loaded = config.load_config(self.tmp)
        self.assertEqual(loaded["project"]["region"], "us-east-1")
        self.assertEqual(loaded["aws"]["account_id"], "444455556666")
        self.assertEqual(loaded["project"]["ami_id"], "ami-0abcdef1234567890")


class TestAwsErrorsAndBootstrapSafety(TempRepoTestCase):
    def test_classify_aws_errors(self) -> None:
        self.assertEqual(aws_ops.classify_aws_error("with an explicit deny in a service control policy: arn:aws:organizations::..."), "scp_denied")
        self.assertEqual(aws_ops.classify_aws_error("Unable to locate credentials. You can configure credentials"), "missing_credentials")
        self.assertEqual(aws_ops.classify_aws_error("Error loading SSO Token: Token has expired"), "sso_expired")
        self.assertEqual(aws_ops.classify_aws_error("An error occurred (AccessDenied) when calling ListBuckets"), "access_denied")

    def test_validate_detects_missing_creds_and_scp_denial(self) -> None:
        config.save_config(self.tmp, _make_sample_config())
        with (
            mock.patch.object(terraform_ops, "terraform_fmt_check", return_value=terraform_ops.CommandResult(0, "", "")),
            mock.patch.object(aws_ops, "get_caller_identity", return_value=aws_ops.AwsCallResult(False, None, "missing_credentials", "Unable to locate credentials")),
        ):
            code, _, err = self._run_cli(["validate"])
        self.assertEqual(code, 1)
        self.assertIn("credentials are not configured", err)

        with (
            mock.patch.object(terraform_ops, "terraform_fmt_check", return_value=terraform_ops.CommandResult(0, "", "")),
            mock.patch.object(aws_ops, "get_caller_identity", return_value=aws_ops.AwsCallResult(True, {"Account": "111122223333", "Arn": "arn:aws:iam::111122223333:user/u"})),
            mock.patch.object(aws_ops, "lookup_al2023_ami", return_value=aws_ops.AwsCallResult(False, None, "scp_denied", "explicit deny in a service control policy")),
        ):
            code, _, err = self._run_cli(["validate"])
        self.assertEqual(code, 1)
        self.assertIn("Service Control Policy", err)

    def test_bootstrap_refuses_foreign_bucket_and_existing_oidc(self) -> None:
        config.save_config(self.tmp, _make_sample_config())
        with (
            mock.patch.object(aws_ops, "get_caller_identity", return_value=aws_ops.AwsCallResult(True, {"Account": "111122223333", "Arn": "arn"})),
            mock.patch.object(aws_ops, "inspect_s3_bucket", return_value={"exists": True, "accessible": True, "error_kind": "", "message": "", "owned_by_infraopsx": False, "has_policy": True}),
        ):
            code, _, err = self._run_cli(["bootstrap", "--plan-only"])
        self.assertEqual(code, 1)
        self.assertIn("Refusing to adopt foreign S3 bucket", err)

        with (
            mock.patch.object(aws_ops, "get_caller_identity", return_value=aws_ops.AwsCallResult(True, {"Account": "111122223333", "Arn": "arn"})),
            mock.patch.object(aws_ops, "inspect_s3_bucket", return_value={"exists": False, "accessible": False, "error_kind": "not_found", "message": "", "owned_by_infraopsx": False, "has_policy": False}),
            mock.patch.object(aws_ops, "inspect_github_oidc_provider", return_value={"checked": True, "exists": True, "arn": "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com"}),
        ):
            code, out, _ = self._run_cli(["bootstrap", "--plan-only"])
        self.assertEqual(code, 1)
        self.assertIn("already has GitHub OIDC provider", out)


class TestDeployRollbackAndDestroySafeguards(TempRepoTestCase):
    def test_disabled_environment_is_rejected(self) -> None:
        config.save_config(self.tmp, _make_sample_config())
        code, _, err = self._run_cli(["plan", "test"])
        self.assertEqual(code, 1)
        self.assertIn("disabled", err)

    def test_plan_bootstrap_delegates_to_plan_only_bootstrap(self) -> None:
        config.save_config(self.tmp, _make_sample_config())
        with (
            mock.patch.object(aws_ops, "get_caller_identity", return_value=aws_ops.AwsCallResult(True, {"Account": "111122223333"})),
            mock.patch.object(aws_ops, "inspect_s3_bucket", return_value={"exists": False, "accessible": False, "error_kind": "not_found", "message": "", "owned_by_infraopsx": False, "has_policy": False}),
            mock.patch.object(aws_ops, "inspect_github_oidc_provider", return_value={"checked": True, "exists": False, "arn": None}),
            mock.patch.object(terraform_ops, "terraform_init_bootstrap", return_value=terraform_ops.CommandResult(0, "", "")),
            mock.patch.object(terraform_ops, "terraform_plan", return_value=terraform_ops.CommandResult(0, "Plan: 24 to add, 0 to change, 0 to destroy.", "")),
            mock.patch.object(terraform_ops, "terraform_apply_plan") as mock_apply,
        ):
            code, out, _ = self._run_cli(["plan", "bootstrap"])
        self.assertEqual(code, 0)
        self.assertIn("Plan-only mode; skipping apply", out)
        mock_apply.assert_not_called()

    def test_deploy_enforces_plan_approval_and_prod_typed_confirmation(self) -> None:
        cfg = _make_sample_config()
        cfg["environments"]["prod"]["enabled"] = True
        config.save_config(self.tmp, cfg)

        # Dev deploy declined before apply -> apply never called
        with (
            mock.patch.object(aws_ops, "get_caller_identity", return_value=aws_ops.AwsCallResult(True, {"Account": "111122223333"})),
            mock.patch.object(terraform_ops, "terraform_init_env", return_value=terraform_ops.CommandResult(0, "", "")),
            mock.patch.object(terraform_ops, "terraform_plan", return_value=terraform_ops.CommandResult(0, "Plan: 71 to add, 0 to change, 0 to destroy.", "")),
            mock.patch.object(terraform_ops, "terraform_apply_plan") as mock_apply,
            mock.patch("builtins.input", return_value="n"),
        ):
            code, out, _ = self._run_cli(["deploy", "dev"])
        self.assertEqual(code, 0)
        self.assertIn("aborted before Terraform apply", out)
        mock_apply.assert_not_called()

        # Prod deploy requires exact typed phrase
        with mock.patch("builtins.input", return_value="yes"):
            code, _, err = self._run_cli(["deploy", "prod"])
        self.assertEqual(code, 1)
        self.assertIn("Production confirmation did not match", err)

    def test_destroy_protects_dev_and_prod(self) -> None:
        cfg = _make_sample_config()
        cfg["environments"]["prod"]["enabled"] = True
        config.save_config(self.tmp, cfg)

        with (
            mock.patch("builtins.input", return_value="n"),
            mock.patch.object(terraform_ops, "terraform_destroy") as mock_des,
        ):
            code, out, _ = self._run_cli(["destroy", "dev"])
        self.assertEqual(code, 0)
        self.assertIn("Destroy cancelled", out)
        mock_des.assert_not_called()

        with (
            mock.patch("builtins.input", return_value="destroy prod"),
            mock.patch.object(terraform_ops, "terraform_destroy") as mock_des,
        ):
            code, _, err = self._run_cli(["destroy", "prod"])
        self.assertEqual(code, 1)
        self.assertIn("Confirmation mismatch", err)
        mock_des.assert_not_called()

    def test_rollback_delegates_to_script_with_prod_guard(self) -> None:
        cfg = _make_sample_config()
        cfg["environments"]["prod"]["enabled"] = True
        config.save_config(self.tmp, cfg)

        with (
            mock.patch("builtins.input", return_value="ROLLBACK infraopsx-prod"),
            mock.patch.object(subprocess, "run", return_value=mock.Mock(returncode=0)) as mock_run,
        ):
            code, _, _ = self._run_cli(["rollback", "prod", "2"])
        self.assertEqual(code, 0)
        call_args, call_kwargs = mock_run.call_args
        self.assertEqual(call_args[0], ["bash", "scripts/rollback.sh", "prod", "2"])
        self.assertEqual(call_kwargs["env"]["PRODUCTION_DEPLOYMENT_APPROVED"], "true")
        self.assertEqual(call_kwargs["env"]["APP_DOMAIN"], "api.example.com")

    def test_doctor_reports_scp_and_git_status(self) -> None:
        config.save_config(self.tmp, _make_sample_config())
        ok_checks = [
            platform_info.ToolCheck("python3", True, True, "3.14.10", True),
            platform_info.ToolCheck("git", True, True, "2.56.1", True),
            platform_info.ToolCheck("terraform", True, True, "1.16.0", True),
            platform_info.ToolCheck("aws", True, True, "2.17.0", True),
            platform_info.ToolCheck("docker", True, True, "29.10.1", True),
            platform_info.ToolCheck("jq", True, True, "1.8", True),
        ]
        with (
            mock.patch.object(platform_info, "check_prerequisites", return_value=("ubuntu", ok_checks)),
            mock.patch.object(commands, "_check_git_branch", return_value=("main", "origin/master")),
            mock.patch.object(aws_ops, "get_caller_identity", return_value=aws_ops.AwsCallResult(True, {"Account": "111122223333"})),
            mock.patch.object(aws_ops, "lookup_al2023_ami", return_value=aws_ops.AwsCallResult(False, None, "scp_denied", "explicit deny in a service control policy")),
        ):
            code, out, err = self._run_cli(["doctor"])
        self.assertEqual(code, 1)
        self.assertIn("origin/master", out)
        self.assertIn("Service Control Policy", err)

    def test_fallback_yaml_parses_unindented_sequences_and_inline_lists(self) -> None:
        sample = """
environments:
  dev:
    enabled: true
    alb_ingress_cidrs:
    - 10.0.0.0/8
    - 192.168.0.0/16
  test:
    enabled: false
    alb_ingress_cidrs: ["0.0.0.0/0"]
"""
        parsed = yaml_io._fallback_load(sample)
        self.assertEqual(parsed["environments"]["dev"]["alb_ingress_cidrs"], ["10.0.0.0/8", "192.168.0.0/16"])
        self.assertEqual(parsed["environments"]["test"]["alb_ingress_cidrs"], ["0.0.0.0/0"])


if __name__ == "__main__":
    unittest.main()
