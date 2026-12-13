"""Cross-platform OS detection and prerequisite checks."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys


@dataclass(frozen=True)
class ToolCheck:
    name: str
    required: bool
    installed: bool
    version: str
    ok: bool
    note: str = ""
    install_hint: str = ""


def detect_os() -> str:
    system = platform.system().lower()
    if system == "darwin":
        return "macos"
    if system == "windows":
        return "windows"
    if system == "linux":
        release = platform.release().lower()
        version_txt = ""
        try:
            version_txt = Path("/proc/version").read_text(encoding="utf-8", errors="ignore").lower()
        except OSError:
            pass
        if "microsoft" in release or "wsl" in release or "microsoft" in version_txt:
            return "wsl2"
        os_release = ""
        try:
            os_release = Path("/etc/os-release").read_text(encoding="utf-8", errors="ignore").lower()
        except OSError:
            pass
        if "arch" in os_release:
            return "arch"
        if "ubuntu" in os_release or "debian" in os_release:
            return "debian"
        if "fedora" in os_release or "rhel" in os_release or "centos" in os_release:
            return "fedora"
        return "linux"
    return system


def _run_version(cmd: list[str]) -> tuple[bool, str]:
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return False, ""
    output = (proc.stdout or proc.stderr or "").strip().splitlines()
    return proc.returncode == 0, output[0] if output else ""


def _parse_semver(text: str) -> tuple[int, int, int] | None:
    match = re.search(r"(\d+)\.(\d+)(?:\.(\d+))?", text)
    if not match:
        return None
    return int(match.group(1)), int(match.group(2)), int(match.group(3) or 0)


def _install_hint(tool: str, os_name: str) -> str:
    hints: dict[str, dict[str, str]] = {
        "git": {
            "arch": "pacman -S git",
            "debian": "apt-get update && apt-get install -y git",
            "wsl2": "apt-get update && apt-get install -y git",
            "fedora": "dnf install -y git",
            "macos": "brew install git",
        },
        "terraform": {
            "arch": "Install Terraform >= 1.10.0 from https://developer.hashicorp.com/terraform/install",
            "debian": "Install HashiCorp APT repo & terraform >= 1.10.0: https://developer.hashicorp.com/terraform/install",
            "wsl2": "Install HashiCorp APT repo & terraform >= 1.10.0: https://developer.hashicorp.com/terraform/install",
            "fedora": "Install HashiCorp DNF repo & terraform >= 1.10.0: https://developer.hashicorp.com/terraform/install",
            "macos": "brew tap hashicorp/tap && brew install hashicorp/tap/terraform",
        },
        "aws": {
            "arch": "Install AWS CLI v2 to ~/.local/share/aws-cli (no sudo): https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html",
            "debian": "Install AWS CLI v2 zip bundle to ~/.local/share/aws-cli: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html",
            "wsl2": "Install AWS CLI v2 inside WSL2: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html",
            "fedora": "Install AWS CLI v2 zip bundle to ~/.local/share/aws-cli: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html",
            "macos": "brew install awscli",
        },
        "docker": {
            "arch": "Install docker & docker-compose, start daemon, and add user to docker group",
            "debian": "Install Docker Engine & Compose plugin: https://docs.docker.com/engine/install/ubuntu/",
            "wsl2": "Enable Docker Desktop WSL2 integration or install Docker Engine in WSL2",
            "fedora": "Install Docker Engine & Compose plugin: https://docs.docker.com/engine/install/fedora/",
            "macos": "Install Docker Desktop for Mac (or Colima + docker + docker-compose)",
        },
        "node": {
            "arch": "Install Node.js 22 LTS via nvm: nvm install 22 && nvm use 22",
            "debian": "Install Node.js 22 LTS via nvm: nvm install 22 && nvm use 22",
            "wsl2": "Install Node.js 22 LTS via nvm: nvm install 22 && nvm use 22",
            "fedora": "Install Node.js 22 LTS via nvm: nvm install 22 && nvm use 22",
            "macos": "Install Node.js 22 LTS via nvm or brew install node@22",
        },
        "jq": {
            "arch": "pacman -S jq",
            "debian": "apt-get install -y jq",
            "wsl2": "apt-get install -y jq",
            "fedora": "dnf install -y jq",
            "macos": "brew install jq",
        },
    }
    if tool not in hints:
        return "See documentation for installation instructions."
    return hints[tool].get(os_name, hints[tool].get("debian", "See official installation docs."))


def check_prerequisites() -> tuple[str, list[ToolCheck]]:
    os_name = detect_os()
    checks: list[ToolCheck] = []

    py_ver = f"{sys.version_info.major}.{sys.version_info.minor}.{sys.version_info.micro}"
    checks.append(
        ToolCheck(
            name="python3",
            required=True,
            installed=True,
            version=py_ver,
            ok=sys.version_info >= (3, 10),
            note="" if sys.version_info >= (3, 10) else "Python >= 3.10 required",
        )
    )

    if shutil.which("git"):
        ok_cmd, out = _run_version(["git", "--version"])
        checks.append(ToolCheck("git", True, True, out, ok_cmd, install_hint=_install_hint("git", os_name)))
    else:
        checks.append(ToolCheck("git", True, False, "missing", False, "Not found in PATH", _install_hint("git", os_name)))

    if shutil.which("terraform"):
        ok_cmd, out = _run_version(["terraform", "version"])
        ver = _parse_semver(out)
        valid = bool(ok_cmd and ver and ver >= (1, 10, 0))
        note = "" if valid else "Terraform >= 1.10.0 required for S3 native lockfiles"
        checks.append(ToolCheck("terraform", True, True, out, valid, note, _install_hint("terraform", os_name)))
    else:
        checks.append(ToolCheck("terraform", True, False, "missing", False, "Required >= 1.10.0", _install_hint("terraform", os_name)))

    if shutil.which("aws"):
        ok_cmd, out = _run_version(["aws", "--version"])
        ver = _parse_semver(out)
        if not ok_cmd:
            note = "aws --version failed; verify AWS CLI installation"
        elif ver is None:
            note = "Unable to parse AWS CLI version; AWS CLI v2 recommended"
        elif ver[0] < 2:
            note = "AWS CLI v1 detected; AWS CLI v2 recommended (required for SSO/ECR v2 features)"
        else:
            note = ""
        checks.append(ToolCheck("aws", True, True, out, ok_cmd, note, _install_hint("aws", os_name)))
    else:
        checks.append(ToolCheck("aws", True, False, "missing", False, "Required for AWS operations", _install_hint("aws", os_name)))

    if shutil.which("docker"):
        ok_cmd, out = _run_version(["docker", "--version"])
        daemon_ok, _ = _run_version(["docker", "info", "--format", "{{.ServerVersion}}"])
        note = "" if daemon_ok else "Docker CLI installed, but daemon socket is unreachable (start Docker / check permissions)"
        checks.append(ToolCheck("docker", True, True, out, ok_cmd and daemon_ok, note, _install_hint("docker", os_name)))
    else:
        checks.append(ToolCheck("docker", True, False, "missing", False, "Required to build/publish container images", _install_hint("docker", os_name)))

    if shutil.which("docker"):
        ok_dc, out_dc = _run_version(["docker", "compose", "version"])
        if not ok_dc and shutil.which("docker-compose"):
            ok_dc, out_dc = _run_version(["docker-compose", "--version"])
        checks.append(ToolCheck("docker-compose", False, ok_dc, out_dc or "missing", ok_dc, "" if ok_dc else "Docker Compose plugin not detected", _install_hint("docker", os_name)))

    if shutil.which("node"):
        ok_cmd, out = _run_version(["node", "--version"])
        ver = _parse_semver(out)
        valid = bool(ok_cmd and ver and ver[0] == 22)
        note = "" if valid else "Node.js v22 LTS expected for local application tests (nvm use 22)"
        checks.append(ToolCheck("node", False, True, out, valid, note, _install_hint("node", os_name)))
    else:
        checks.append(ToolCheck("node", False, False, "missing", False, "Optional locally unless running Node unit/integration tests", _install_hint("node", os_name)))

    if shutil.which("jq"):
        ok_cmd, out = _run_version(["jq", "--version"])
        checks.append(ToolCheck("jq", True, True, out, ok_cmd, install_hint=_install_hint("jq", os_name)))
    else:
        checks.append(ToolCheck("jq", True, False, "missing", False, "Required by deploy.sh and rollback.sh", _install_hint("jq", os_name)))

    for opt in ("checkov", "tflint", "gitleaks", "trivy"):
        if shutil.which(opt):
            _, out = _run_version([opt, "--version"])
            checks.append(ToolCheck(opt, False, True, out or "installed", True))
        else:
            checks.append(ToolCheck(opt, False, False, "not installed (Docker/CI fallback available)", True))

    return os_name, checks
