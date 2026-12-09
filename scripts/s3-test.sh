#!/bin/sh
set -eu

endpoint="127.0.0.1:$S3_TEST_PORT"
state="${TMPDIR:-/tmp}/gimme-rustfs-test.$(id -u).$S3_TEST_PORT"

native_pid() {
  pid=$(cat "$state/pid" 2>/dev/null) || return 1
  case "$pid" in
    ''|0|1|*[!0-9]*) return 1 ;;
  esac
  data_dir=$(cat "$state/data-dir" 2>/dev/null) || return 1
  [ -n "$data_dir" ] || return 1
  # Match the unique data path before signalling a potentially reused PID.
  args=$(ps -ww -p "$pid" -o args= 2>/dev/null) || return 1
  case "$args" in
    *" $data_dir") printf '%s\n' "$pid" ;;
    *) return 1 ;;
  esac
}

stop_native() {
  if running_pid=$(native_pid); then
    kill "$running_pid" 2>/dev/null || true
    attempt=0
    while native_pid >/dev/null && [ "$attempt" -lt 5 ]; do
      sleep 1
      attempt=$((attempt + 1))
    done
    if running_pid=$(native_pid); then
      kill -KILL "$running_pid" 2>/dev/null || true
    fi
  fi
  rm -rf "$state"
}

stop_docker() {
  docker rm -fv "$RUSTFS_CONTAINER" >/dev/null 2>&1 || true
}

if [ "$1" = stop ]; then
  if [ -d "$state" ]; then
    stop_native
  elif [ "$S3_MODE" != native ]; then
    stop_docker
  fi
  exit 0
fi

if [ -d "$state" ]; then
  stop_native
fi

if [ "$S3_MODE" != native ] && docker info >/dev/null 2>&1; then
  mode=docker
  echo "Starting RustFS $RUSTFS_VERSION in Docker..."
  stop_docker
  docker run -d --name "$RUSTFS_CONTAINER" \
    -p "$endpoint:9000" \
    -e RUSTFS_ACCESS_KEY -e RUSTFS_SECRET_KEY \
    --tmpfs /data:uid=10001,gid=10001,mode=0750 \
    "rustfs/rustfs:$RUSTFS_VERSION"
else
  mode=native
  if ! command -v rustfs >/dev/null 2>&1; then
    echo "ERROR: native RustFS requires a rustfs binary on PATH" >&2
    exit 1
  fi
  if curl -s -o /dev/null --max-time 2 "http://$endpoint/"; then
    echo "ERROR: the S3 test endpoint $endpoint is already in use" >&2
    exit 1
  fi
  echo "Starting native RustFS..."
  mkdir -m 700 "$state"
  trap 'stop_native' EXIT
  data_dir=$(mktemp -d "$state/data.XXXXXX")
  printf '%s\n' "$data_dir" > "$state/data-dir"
  RUSTFS_CONSOLE_ENABLE=false RUSTFS_OBS_LOG_DIRECTORY="$state/logs" \
    nohup rustfs --address "$endpoint" "$data_dir" </dev/null >"$state/rustfs.log" 2>&1 &
  printf '%s\n' "$!" > "$state/pid"
fi

echo "Waiting for the S3 API at $endpoint..."
attempt=1
while [ "$attempt" -le 15 ]; do
  if curl -fsS -o /dev/null --max-time 2 "http://$endpoint/health/ready" 2>/dev/null; then
    echo "RustFS ready."
    trap - EXIT
    exit 0
  fi
  echo "  attempt $attempt/15..."
  attempt=$((attempt + 1))
  sleep 2
done

echo "ERROR: the S3 API at $endpoint did not become ready" >&2
if [ "$mode" = docker ]; then
  docker logs "$RUSTFS_CONTAINER"
else
  cat "$state/rustfs.log"
fi
exit 1
