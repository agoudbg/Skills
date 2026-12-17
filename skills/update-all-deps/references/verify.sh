#!/usr/bin/env bash
# Isolated verification harness for dependency upgrades (npm + Prisma + Redis template).
# Adapt SRC_DIR (required), the env block and the smoke cases to the project.
#
# Usage: SRC_DIR=/path/to/repo verify.sh sync|install|generate|typecheck|versions|smoke|redis-up|redis-down|cleanup
set -euo pipefail

: "${SRC_DIR:?set SRC_DIR to the repository that should be verified}"
WORK_DIR="${WORK_DIR:-${TMPDIR:-/tmp}/$(basename "$SRC_DIR")-verify}"
TEST_REDIS_PORT="${TEST_REDIS_PORT:-6399}"

# Keep caches (npm logs, Prisma engines) inside the temporary area. Only npm's cache is
# redirected here; run git with the real HOME or signing and identity are lost.
export HOME="${TMPDIR:-/tmp}/$(basename "$SRC_DIR")-home"
export npm_config_cache="$HOME/npm-cache"
export PRISMA_HIDE_UPDATE_MESSAGE=1
export CHECKPOINT_DISABLE=1
export DATABASE_URL="${DATABASE_URL:-mysql://user:password@127.0.0.1:3306/test}"
export SHADOW_DATABASE_URL="${SHADOW_DATABASE_URL:-mysql://user:password@127.0.0.1:3306/test_shadow}"
export REDIS_URL="redis://127.0.0.1:${TEST_REDIS_PORT}"
export PORT="${PORT:-3999}"
export TOKEN="${TOKEN:-verify-token}"
mkdir -p "$HOME"

in_work() { (cd "$WORK_DIR" && "$@"); }

start_script() {
  in_work node -e 'process.stdout.write(require("./package.json").scripts.start)'
}

cmd_sync() {
  mkdir -p "$WORK_DIR"
  rsync -a --delete --exclude node_modules --exclude .git --exclude .env --exclude .ts-node "$SRC_DIR/" "$WORK_DIR/"
}

cmd_install() {
  in_work npm ci --no-audit --no-fund --loglevel=warn
}

cmd_generate() {
  in_work npx prisma generate
}

cmd_typecheck() {
  echo "tsc version: $(in_work npx tsc --version)"
  in_work npx tsc --noEmit -p tsconfig.json
}

cmd_versions() {
  in_work node -e 'for (const p of ["typescript","tsx","express","@prisma/client","prisma","redis","dotenv","@types/node"]) { try { console.log(p.padEnd(18), require(p+"/package.json").version) } catch { console.log(p.padEnd(18), "(not installed)") } }'
}

cmd_redis_up() {
  if ! redis-cli -p "$TEST_REDIS_PORT" ping >/dev/null 2>&1; then
    mkdir -p "$WORK_DIR"
    nohup redis-server --port "$TEST_REDIS_PORT" --save "" --appendonly no --dir "$WORK_DIR" >"$WORK_DIR/redis.log" 2>&1 &
    for _ in $(seq 1 20); do redis-cli -p "$TEST_REDIS_PORT" ping >/dev/null 2>&1 && break; sleep 0.25; done
  fi
  redis-cli -p "$TEST_REDIS_PORT" ping
}

cmd_redis_down() {
  if redis-cli -p "$TEST_REDIS_PORT" ping >/dev/null 2>&1; then
    redis-cli -p "$TEST_REDIS_PORT" shutdown nosave >/dev/null
  fi
  echo "test redis stopped"
}

listener_pids() {
  # lsof exits with 1 when nothing matches; that must not abort the script.
  lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN | tr '\n' ' ' || true
}

cmd_smoke() {
  cmd_redis_up
  local pid_file="$WORK_DIR/server.pid"
  if [ -n "$(listener_pids)" ]; then
    echo "PORT $PORT ALREADY IN USE"; exit 1
  fi
  rm -f "$WORK_DIR/server.log"
  (cd "$WORK_DIR" && PATH="$WORK_DIR/node_modules/.bin:$PATH" nohup sh -c "exec $(start_script)" >"$WORK_DIR/server.log" 2>&1 & echo $! >"$pid_file")
  local base="http://127.0.0.1:${PORT}"
  local ok=0
  for _ in $(seq 1 60); do
    if curl -sf "$base/" >/dev/null; then ok=1; break; fi
    sleep 0.5
  done
  if [ "$ok" != 1 ]; then
    echo "SERVER DID NOT START"; cat "$WORK_DIR/server.log"
    kill "$(cat "$pid_file")" 2>/dev/null || true
    exit 1
  fi
  # Adapt these requests to the project's endpoints. --max-time keeps a hanging request from blocking the run.
  echo "[GET /] $(curl -s --max-time 60 "$base/")"
  echo "[GET /health] $(curl -s --max-time 60 "$base/health")"
  echo "[redis keys] $(redis-cli -p "$TEST_REDIS_PORT" keys '*' | sort | tr '\n' ' ')"
  # The recorded pid can be a wrapper; the listening process is the one that must stop.
  local server_pid; server_pid="$(cat "$pid_file")"
  local pids; pids="$(listener_pids)"
  kill -TERM $server_pid $pids 2>/dev/null || true
  for _ in $(seq 1 40); do [ -z "$(listener_pids)" ] || break; sleep 0.25; done
  kill -KILL $server_pid $pids 2>/dev/null || true
  for _ in $(seq 1 20); do [ -z "$(listener_pids)" ] || break; sleep 0.25; done
  echo "--- server.log head ---"
  grep -vE "^\s+at |^\s*$" "$WORK_DIR/server.log" | head -3 | cut -c1-120
  redis-cli -p "$TEST_REDIS_PORT" flushall >/dev/null
  if [ -n "$(listener_pids)" ]; then
    echo "SERVER STILL RUNNING on port $PORT"
    for pid in $(listener_pids); do kill -9 "$pid" 2>/dev/null || true; done
    exit 1
  fi
}

cmd_cleanup() {
  cmd_redis_down
  rm -f "$WORK_DIR/server.log" "$WORK_DIR/server.pid"
}

for cmd in "$@"; do
  "cmd_${cmd//-/_}"
done
