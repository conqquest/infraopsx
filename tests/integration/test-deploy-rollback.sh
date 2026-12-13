#!/usr/bin/env bash
set -Eeuo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/infraopsx-deploy-test.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$TMP_DIR/bin" "$TMP_DIR/state"

export PATH="$TMP_DIR/bin:$PATH"
export MOCK_STATE_DIR="$TMP_DIR/state"
export DEPLOY_LOG_PATH="$TMP_DIR/deploy.jsonl"
export DEPLOY_POLL_INTERVAL=0
export HEALTH_POLL_INTERVAL=0
export TARGET_HEALTH_ATTEMPTS=2
export ENDPOINT_HEALTH_ATTEMPTS=2

cat > "$TMP_DIR/bin/aws" <<'EOF'
#!/usr/bin/env python3
import json
import os
import sys
from pathlib import Path

state_dir = Path(os.environ["MOCK_STATE_DIR"])
state_file = state_dir / "aws_state.json"
calls_file = state_dir / "aws_calls.log"

with calls_file.open("a") as fh:
    fh.write(" ".join(sys.argv[1:]) + "\n")

state = json.loads(state_file.read_text())

args = sys.argv[1:]
# Strip --region <val> --output <val> etc.
def get_opt(flag, default=None):
    if flag in args:
        idx = args.index(flag)
        if idx + 1 < len(args):
            return args[idx + 1]
    return default

service = args[0]
op = args[1]

if service == "ssm" and op == "get-parameter":
    name = get_opt("--name")
    if name not in state["ssm"]:
        sys.exit(255)
    print(state["ssm"][name])
elif service == "ssm" and op == "put-parameter":
    name = get_opt("--name")
    val = get_opt("--value")
    state["ssm"][name] = val
    state_file.write_text(json.dumps(state))
elif service == "autoscaling" and op == "describe-auto-scaling-groups":
    print(json.dumps({"AutoScalingGroups": [state["asg"]]}))
elif service == "autoscaling" and op == "describe-instance-refreshes":
    rid = get_opt("--instance-refresh-ids")
    if rid:
        ref = state["refreshes"][rid]
        if ref["Status"] == "InProgress" and state.get("fail_refresh"):
            ref["Status"] = "RollbackSuccessful"
            state["asg"]["LaunchTemplate"]["Version"] = state["rollback_to_lt"]
            state_file.write_text(json.dumps(state))
        elif ref["Status"] == "InProgress":
            ref["Status"] = "Successful"
            state_file.write_text(json.dumps(state))
        print(ref["Status"])
    else:
        active = [r["InstanceRefreshId"] for r in state["refreshes"].values() if r["Status"] in ("InProgress", "Pending")]
        print(active[0] if active else "None")
elif service == "ec2" and op == "describe-launch-template-versions":
    ver = get_opt("--versions")
    if ver == "$Latest":
        ver = str(max(int(k) for k in state["lt_versions"].keys()))
    print(state["lt_versions"][str(ver)]["UserData"])
elif service == "ec2" and op == "create-launch-template-version":
    lt_data = json.loads(get_opt("--launch-template-data"))
    next_ver = str(max(int(k) for k in state["lt_versions"].keys()) + 1)
    state["lt_versions"][next_ver] = {"UserData": lt_data["UserData"]}
    state_file.write_text(json.dumps(state))
    print(next_ver)
elif service == "autoscaling" and op == "update-auto-scaling-group":
    lt_arg = get_opt("--launch-template")
    if lt_arg:
        for part in lt_arg.split(","):
            k, v = part.split("=", 1)
            if k == "Version":
                state["rollback_to_lt"] = state["asg"]["LaunchTemplate"]["Version"]
                state["asg"]["LaunchTemplate"]["Version"] = v
    min_s = get_opt("--min-size")
    des_c = get_opt("--desired-capacity")
    if min_s is not None:
        state["asg"]["MinSize"] = int(min_s)
    if des_c is not None:
        state["asg"]["DesiredCapacity"] = int(des_c)
    state_file.write_text(json.dumps(state))
elif service == "autoscaling" and op == "start-instance-refresh":
    prefs = json.loads(get_opt("--preferences"))
    state["last_refresh_prefs"] = prefs
    rid = f"refresh-{len(state['refreshes']) + 1}"
    state["refreshes"][rid] = {"InstanceRefreshId": rid, "Status": "InProgress"}
    state_file.write_text(json.dumps(state))
    print(rid)
elif service == "elbv2" and op == "describe-load-balancers":
    print(state["alb_dns"])
elif service == "elbv2" and op == "describe-target-health":
    if state.get("fail_target_health"):
        print("0")
    else:
        print(str(state["asg"]["DesiredCapacity"]))
else:
    sys.stderr.write(f"Unexpected mock aws call: {args}\n")
    sys.exit(1)
EOF
chmod +x "$TMP_DIR/bin/aws"

cat > "$TMP_DIR/bin/curl" <<'EOF'
#!/usr/bin/env python3
import base64
import json
import os
import re
import sys
from pathlib import Path

state_dir = Path(os.environ["MOCK_STATE_DIR"])
state = json.loads((state_dir / "aws_state.json").read_text())
curl_calls = state_dir / "curl_calls.log"
with curl_calls.open("a") as fh:
    fh.write(" ".join(sys.argv[1:]) + "\n")

if "-k" in sys.argv[1:] or "--insecure" in sys.argv[1:]:
    sys.stderr.write("Insecure curl flag used!\n")
    sys.exit(99)

url = sys.argv[-1]
if state.get("fail_ready") and url.endswith("/ready"):
    sys.exit(22)

lt_ver = state["asg"]["LaunchTemplate"]["Version"]
ud = base64.b64decode(state["lt_versions"][lt_ver]["UserData"]).decode()
m = re.search(r"^IMAGE_URI='([^']*)'$", ud, re.M)
img = m.group(1) if m else ""
digest = img.split("@", 1)[1] if "@" in img else "none"

if url.endswith("/ready"):
    print(json.dumps({"status": "ready", "database": "available"}))
elif url.endswith("/version"):
    print(json.dumps({"name": "infraopsx-api", "version": digest, "environment": state["env"]}))
else:
    sys.exit(22)
EOF
chmod +x "$TMP_DIR/bin/curl"

make_userdata_b64() {
  local img="$1"
  printf "#!/bin/bash\nREGION='ap-south-1'\nENVIRONMENT='dev'\nIMAGE_URI='%s'\n" "$img" | base64 | tr -d '\n'
}

reset_state() {
  local env="$1" desired="$2" lt_ver="$3" img="$4"
  python3 - "$MOCK_STATE_DIR/aws_state.json" "$env" "$desired" "$lt_ver" "$img" <<'PY'
import base64, json, sys
from pathlib import Path
path, env, desired, lt_ver, img = sys.argv[1:]
ud = base64.b64encode(f"#!/bin/bash\nREGION='ap-south-1'\nENVIRONMENT='{env}'\nIMAGE_URI='{img}'\n".encode()).decode()
state = {
    "env": env,
    "alb_dns": f"infraopsx-{env}-alb-123456.ap-south-1.elb.amazonaws.com",
    "ssm": {},
    "asg": {
        "LaunchTemplate": {"LaunchTemplateId": "lt-0123456789abcdef0", "Version": lt_ver},
        "TargetGroupARNs": ["arn:aws:elasticloadbalancing:ap-south-1:123456789012:targetgroup/infraopsx/123"],
        "DesiredCapacity": int(desired),
        "MinSize": int(desired),
        "MaxSize": 2 if env != "prod" else 4,
        "Tags": [
            {"Key": "TargetMinSize", "Value": "1" if env != "prod" else "2"},
            {"Key": "TargetDesiredCapacity", "Value": "1" if env != "prod" else "2"},
        ],
    },
    "lt_versions": {lt_ver: {"UserData": ud}},
    "refreshes": {},
    "fail_refresh": False,
    "fail_ready": False,
    "fail_target_health": False,
}
Path(path).write_text(json.dumps(state))
PY
  : > "$MOCK_STATE_DIR/aws_calls.log"
  : > "$MOCK_STATE_DIR/curl_calls.log"
}

DIGEST1="123456789012.dkr.ecr.ap-south-1.amazonaws.com/infraopsx/dev/api@sha256:$(printf 'a%.0s' {1..64})"
DIGEST2="123456789012.dkr.ecr.ap-south-1.amazonaws.com/infraopsx/dev/api@sha256:$(printf 'b%.0s' {1..64})"
DIGEST3="123456789012.dkr.ecr.ap-south-1.amazonaws.com/infraopsx/dev/api@sha256:$(printf 'c%.0s' {1..64})"
PROD_DIGEST="123456789012.dkr.ecr.ap-south-1.amazonaws.com/infraopsx/prod/api@sha256:$(printf 'd%.0s' {1..64})"

# 1. Stage 1 -> Stage 2 initial deploy (desired_capacity 0 -> 1)
reset_state dev 0 1 ""
bash "$REPO_ROOT/scripts/deploy.sh" dev "$DIGEST1" >/dev/null
jq -e '.asg.DesiredCapacity == 1 and .asg.MinSize == 1 and .asg.LaunchTemplate.Version == "2"' "$MOCK_STATE_DIR/aws_state.json" >/dev/null
jq -e --arg img "$DIGEST1" '.ssm["/infraopsx/dev/stable-lt-version"] == "2" and .ssm["/infraopsx/dev/stable-image"] == $img' "$MOCK_STATE_DIR/aws_state.json" >/dev/null
echo "PASS 1: Stage 1 -> Stage 2 initial scale-up and embedded LT UserData digest"

# 2. Stage 1 -> Stage 2 failure scales back to 0
reset_state dev 0 1 ""
python3 -c "import json; p='$MOCK_STATE_DIR/aws_state.json'; s=json.load(open(p)); s['fail_ready']=True; json.dump(s,open(p,'w'))"
if bash "$REPO_ROOT/scripts/deploy.sh" dev "$DIGEST1" >/dev/null 2>&1; then
  echo "FAIL 2: expected Stage 1->2 failure to exit non-zero" >&2
  exit 1
fi
jq -e '.asg.DesiredCapacity == 0 and .asg.MinSize == 0 and .asg.LaunchTemplate.Version == "1"' "$MOCK_STATE_DIR/aws_state.json" >/dev/null
echo "PASS 2: Failed initial deploy scales ASG back to 0 cleanly"

# 3. Rolling deployment updates LT version, uses zero-downtime refresh, updates stable & previous-stable
reset_state dev 1 2 "$DIGEST1"
python3 -c "import json; p='$MOCK_STATE_DIR/aws_state.json'; s=json.load(open(p)); s['ssm']['/infraopsx/dev/stable-lt-version']='2'; s['ssm']['/infraopsx/dev/stable-image']='$DIGEST1'; json.dump(s,open(p,'w'))"
bash "$REPO_ROOT/scripts/deploy.sh" dev "$DIGEST2" >/dev/null
jq -e '.asg.LaunchTemplate.Version == "3" and .last_refresh_prefs.MinHealthyPercentage == 100 and .last_refresh_prefs.MaxHealthyPercentage == 200' "$MOCK_STATE_DIR/aws_state.json" >/dev/null
jq -e --arg d1 "$DIGEST1" --arg d2 "$DIGEST2" '
  .ssm["/infraopsx/dev/stable-lt-version"] == "3" and
  .ssm["/infraopsx/dev/previous-stable-lt-version"] == "2" and
  .ssm["/infraopsx/dev/stable-image"] == $d2 and
  .ssm["/infraopsx/dev/previous-stable-image"] == $d1
' "$MOCK_STATE_DIR/aws_state.json" >/dev/null
echo "PASS 3: Rolling deployment creates LT v3, preserves LT v2, records history"

# 4. Failed rolling deployment triggers rollback to LT v3 (immutable DIGEST2)
python3 -c "import json; p='$MOCK_STATE_DIR/aws_state.json'; s=json.load(open(p)); s['fail_refresh']=True; json.dump(s,open(p,'w'))"
if bash "$REPO_ROOT/scripts/deploy.sh" dev "$DIGEST3" >/dev/null 2>&1; then
  echo "FAIL 4: expected failed rolling deploy to exit non-zero" >&2
  exit 1
fi
jq -e '.asg.LaunchTemplate.Version == "3" and .ssm["/infraopsx/dev/stable-lt-version"] == "3"' "$MOCK_STATE_DIR/aws_state.json" >/dev/null
jq -e '(.ssm["/infraopsx/dev/deployment-history"] | fromjson | length) >= 3' "$MOCK_STATE_DIR/aws_state.json" >/dev/null
echo "PASS 4: Failed rolling deploy restores LT v3 without touching mutable image pointers"

# 5. Manual rollback.sh dev (no arg) restores LT v2 (DIGEST1)
python3 -c "import json; p='$MOCK_STATE_DIR/aws_state.json'; s=json.load(open(p)); s['fail_refresh']=False; json.dump(s,open(p,'w'))"
bash "$REPO_ROOT/scripts/rollback.sh" dev >/dev/null
jq -e --arg d1 "$DIGEST1" '.asg.LaunchTemplate.Version == "2" and .ssm["/infraopsx/dev/stable-lt-version"] == "2" and .ssm["/infraopsx/dev/stable-image"] == $d1' "$MOCK_STATE_DIR/aws_state.json" >/dev/null
echo "PASS 5: Manual rollback.sh dev restores previous stable LT v2 and verifies /version"

# 6. Prod deployment blocked when APP_DOMAIN is missing (never disables TLS verification)
reset_state prod 2 1 "$PROD_DIGEST"
if PRODUCTION_DEPLOYMENT_APPROVED=true APP_DOMAIN= bash "$REPO_ROOT/scripts/deploy.sh" prod "$PROD_DIGEST" >/dev/null 2>"$TMP_DIR/prod_err.txt"; then
  echo "FAIL 6: expected prod deploy without APP_DOMAIN to block" >&2
  exit 1
fi
grep -q "Production HTTPS validation is blocked" "$TMP_DIR/prod_err.txt"
! grep -q "create-launch-template-version" "$MOCK_STATE_DIR/aws_calls.log"
echo "PASS 6: Production HTTPS validation blocks cleanly before mutation when APP_DOMAIN is unset"

# 7. Prod deployment validates strict HTTPS against APP_DOMAIN without -k/--insecure
PRODUCTION_DEPLOYMENT_APPROVED=true APP_DOMAIN=api.infraopsx.example.com bash "$REPO_ROOT/scripts/deploy.sh" prod "$PROD_DIGEST" >/dev/null
grep -q "https://api.infraopsx.example.com/ready" "$MOCK_STATE_DIR/curl_calls.log"
grep -q "https://api.infraopsx.example.com/version" "$MOCK_STATE_DIR/curl_calls.log"
echo "PASS 7: Production HTTPS validation checks custom domain with strict TLS verification"
