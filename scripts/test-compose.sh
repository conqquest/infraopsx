#!/usr/bin/env bash
set -Eeuo pipefail

repository_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repository_root/application"
export DB_PASSWORD="${DB_PASSWORD:-infraopsx-local-compose-test-only}"
export DB_NAME=infraopsx
export DB_USER=infraopsx
export DB_PORT="${DB_PORT:-15432}"
export APP_PORT="${APP_PORT:-13000}"
readonly api_url="http://127.0.0.1:${APP_PORT}"

cleanup() {
  local status=$?
  docker compose down
  exit "$status"
}
trap cleanup EXIT

docker compose up --build -d
ready=false
for _ in {1..45}; do
  if curl --fail --silent "$api_url/ready" >/dev/null; then
    ready=true
    break
  fi
  sleep 2
done
[[ "$ready" == true ]] || { docker compose logs --no-color app db; exit 1; }

curl --fail --silent "$api_url/health" | jq -e '.status == "ok"' >/dev/null
curl --fail --silent "$api_url/version" | jq -e '.environment == "local-compose"' >/dev/null
created="$(curl --fail --silent --show-error -X POST "$api_url/api/tasks" \
  -H 'content-type: application/json' --data '{"title":"Compose smoke test"}')"
task_id="$(jq -er '.data.id' <<<"$created")"
curl --fail --silent "$api_url/api/tasks/$task_id" | jq -e '.data.title == "Compose smoke test"' >/dev/null
curl --fail --silent -X PUT "$api_url/api/tasks/$task_id" \
  -H 'content-type: application/json' --data '{"status":"done"}' | jq -e '.data.status == "done"' >/dev/null
curl --fail --silent -X DELETE "$api_url/api/tasks/$task_id" -o /dev/null

docker compose stop db >/dev/null
http_status="$(curl --silent --output /tmp/infraopsx-ready-response.json --write-out '%{http_code}' "$api_url/ready")"
[[ "$http_status" == 503 ]] && jq -e '.status == "not_ready"' /tmp/infraopsx-ready-response.json >/dev/null
docker compose start db >/dev/null
ready=false
for _ in {1..45}; do
  if curl --fail --silent "$api_url/ready" >/dev/null; then
    ready=true
    break
  fi
  sleep 2
done
[[ "$ready" == true ]] || { docker compose logs --no-color app db; exit 1; }

docker compose stop app >/dev/null
if curl --fail --silent --max-time 3 "$api_url/health" >/dev/null; then
  echo 'API remained available after its container was stopped.' >&2
  exit 1
fi
docker compose start app >/dev/null
ready=false
for _ in {1..45}; do
  if curl --fail --silent "$api_url/ready" >/dev/null; then
    ready=true
    break
  fi
  sleep 2
done
[[ "$ready" == true ]] || { docker compose logs --no-color app db; exit 1; }

if ! docker compose exec -T db psql -U "$DB_USER" -d postgres -tAc \
  "SELECT 1 FROM pg_database WHERE datname = 'infraopsx_test'" | grep -q 1; then
  docker compose exec -T db createdb -U "$DB_USER" infraopsx_test
fi
if [[ -s "$HOME/.nvm/nvm.sh" ]]; then
  source "$HOME/.nvm/nvm.sh"
  nvm use 22 >/dev/null
fi
TEST_DB_HOST=127.0.0.1 TEST_DB_PORT="$DB_PORT" TEST_DB_NAME=infraopsx_test \
  TEST_DB_USER="$DB_USER" TEST_DB_PASSWORD="$DB_PASSWORD" \
  npm run test:integration -- --runInBand
echo 'Compose test passed: build, health/version, PostgreSQL-backed CRUD, DB outage/recovery, API stop/recovery and isolated integration test.'
