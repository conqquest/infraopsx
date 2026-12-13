# Phase A — Environment setup

## Scope

This phase records the local development baseline, configures the required Node.js runtime through the existing nvm installation, and identifies setup issues. It does not configure AWS credentials or create AWS resources.

## Development requirements

| Component | Project requirement | Observed baseline |
|---|---|---|
| OS | Linux, x86_64 | Arch Linux, x86_64 |
| Shell | Bash | Bash |
| Node.js | 22 LTS | nvm default set to v22.24.0; v24.19.0 retained |
| npm | Bundled with Node 22 | 10.9.9 under Node 22 (Node 24 has npm 11.17.0) |
| Docker | Docker Engine CLI and working daemon access | CLI 29.10.1; daemon socket access denied to current user |
| Docker Compose | Compose plugin | v5.8.1 |
| Terraform | 1.16.0 baseline | v1.16.0, linux_amd64 |
| AWS CLI | Plan migration from v1 to v2 | v1.46.1 installed from Arch package |
| Git | Local default branch `main` | 2.56.1; local `main` tracks `origin/master` |
| AWS region | `ap-south-1` | Project setting; AWS CLI credentials/profile not configured |

Installations and version selection should be scoped to the current user where practical. Do not remove Node.js 24 merely to use Node.js 22 for this repository.

## Verification record

Commands were run on 2026-12-13 in `/home/kalu/Coding/infraopsx`.

| Check | Result |
|---|---|
| `uname -a` and `/etc/os-release` | Linux x86_64; Arch Linux |
| `locale` | `LANG=en_IN.UTF-8`, `LC_ALL=C.UTF-8`; no locale warning appeared |
| `locale -a` | `en_IN.utf8` and `en_US.utf8` are generated and available |
| `localectl status` | Could not connect to system scope bus in this session; locale itself works, so no locale changes were made |
| `node --version`, `npm --version` after `nvm use default` | `v22.24.0`, `10.9.9` |
| Existing Node installation | `v24.19.0` remains installed under `~/.nvm/versions/node/` |
| `docker --version`, `docker compose version` | Docker 29.10.1 and Compose 5.8.1 |
| Docker daemon | `docker info` failed with permission denied for `/var/run/docker.sock` (owned by `nobody:nobody`, mode `srw-rw----`); container build/run checks cannot pass until daemon access is provided |
| `terraform version` | Terraform v1.16.0, linux_amd64 |
| `aws --version` | AWS CLI v1.46.1, Python 3.14.10 |
| `git --version` | Git 2.56.1 |
| Git worktree and branch | Clean at inspection; local branch is `main`, its upstream is `origin/master` |
| Git identity | Name and email are configured in `~/.gitconfig` |

The repository initially contained an empty README, an empty `.gitignore`, and the planned top-level directories without implementation files. Phase A replaced the README with the project overview and added this setup record. No application or infrastructure code has been changed.

## Node.js 22 setup

The machine already used nvm and had Node.js 24.19.0 installed. Node.js 22.24.0 was installed with nvm and the nvm `default` alias was changed to `22`. Node.js 24 was left installed. In a new Bash shell, nvm selects the default version; in an existing shell, run:

```bash
nvm use default
node --version
npm --version
```

The install required network access. The resulting verified versions were `v22.24.0` and npm `10.9.9`.

## Locale status

`locale` emitted no warning, and both `en_IN.utf8` and `en_US.utf8` are listed by `locale -a`. `localectl` could not query systemd because this session has no system bus. Since the active locale variables resolve, no machine-wide locale configuration was changed.

## Docker access follow-up

The Docker CLI and Compose plugin are installed, but the current user cannot access `/var/run/docker.sock`. This prevents validating the daemon, building images and running Compose. Resolve this through the machine's normal Docker administration process, then verify with:

```bash
docker info
docker run --rm hello-world
```

No socket permissions or group membership were changed from this project session. Later, the Compose stack was run through an explicitly approved elevated execution: image build, API/DB health, CRUD, outage/recovery and PostgreSQL integration passed. Ordinary commands in the restricted session still cannot reach the socket.

## AWS CLI v1 to v2 migration plan

AWS CLI v1.46.1 is currently installed as the Arch package `aws-cli 1.46.1-1` at `/usr/bin/aws`. Migration has not been performed. Keep the current command available until v2 is installed and verified. The intended sequence is:

1. Use AWS's official Linux installer for a current-user installation in `~/.local/share/aws-cli` with its symlink in `~/.local/bin`; this avoids replacing the package-managed v1 files or requiring a system-wide install.
2. Put `~/.local/bin` before `/usr/bin` in the interactive shell PATH and verify `command -v aws` and `aws --version` resolve to v2.
3. Confirm the old package's files and uninstall behavior before deciding whether to remove the Arch package. Keep a working v2 binary available before removing v1.
4. Do not run `aws configure`, store access keys, or test account access in Phase A.

AWS documents the current-user install location and warns that v1 and v2 share the `aws` command name. See [AWS CLI v2 installation instructions](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) and the [AWS CLI v2 migration guide](https://docs.aws.amazon.com/cli/latest/userguide/cliv2-migration.html).

## Git branch status

The local branch is `main`, but it tracks `origin/master` (`git branch -vv` reported `main ... [origin/master]`). This is recorded as a repository configuration mismatch. No remote branch settings or GitHub state were changed. Resolve it deliberately before relying on upstream-based push/pull workflows; no push or commit was made for Phase A.

## Phase A completion checklist

- [x] Inspect repository contents and Git state.
- [x] Verify OS, architecture, locale, Node.js/npm, Docker/Compose, Terraform, AWS CLI and Git.
- [x] Configure Node.js 22 through existing nvm while retaining Node.js 24.
- [x] Confirm locale warning is absent; document system-bus limitation.
- [x] Verify Docker and Compose CLI versions; daemon access and Compose execution are blocked by socket permissions.
- [x] Document a safe AWS CLI v1 to v2 migration plan; migration itself is not required in this phase.
- [x] Document environment requirements and progress.
- [x] Confirm local `main` branch and record its `origin/master` upstream mismatch.

Phase A is complete. Docker daemon access is an operational prerequisite before Phase C can be verified. The Git upstream mismatch should be resolved before upstream-based workflows are needed. The AWS CLI v2 migration remains planned, not executed.
