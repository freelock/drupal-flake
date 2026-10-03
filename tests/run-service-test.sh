#!/usr/bin/env bash
set -euo pipefail

# Run service tests in a short, disposable checkout. The GitLab Nix image runs
# as root, but MariaDB and our PHP-FPM configuration expect an ordinary user.
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TEST=${1:?Usage: run-service-test.sh tests/test-demo.sh}
case "$TEST" in
  tests/test-demo.sh|tests/test-xdebug.sh) ;;
  *) echo "Unsupported service test: $TEST" >&2; exit 1 ;;
esac
WORK=$(mktemp -d /tmp/df-ci-XXXXXX)
ARTIFACTS="$ROOT/test-logs/$(basename "$TEST" .sh)"
mkdir -p "$ARTIFACTS" "$WORK/repo" "$WORK/tmp"
DAEMON_PID=""

cleanup() {
  local status=$?
  # Preserve service logs before removing the fixture, including on failure.
  (
    cd "$WORK/repo"
    find . -type f \( -name '*.log' -o -name 'drupal-status.json' \) -not -path '*/vendor/*' \
      -exec cp --parents '{}' "$ARTIFACTS/" \;
  ) || true
  rm -rf "$WORK"
  if [ -n "$DAEMON_PID" ]; then
    kill "$DAEMON_PID" 2>/dev/null || true
    wait "$DAEMON_PID" 2>/dev/null || true
  fi
  exit "$status"
}
trap cleanup EXIT

cp -R "$ROOT/.gitignore" "$ROOT/flake.nix" "$ROOT/flake.lock" \
  "$ROOT/template" "$ROOT/tests" "$WORK/repo/"
git init --quiet "$WORK/repo"
git -C "$WORK/repo" add .

if [ "$(id -u)" -eq 0 ]; then
  TEST_USER=drupal-ci
  if ! id "$TEST_USER" >/dev/null 2>&1; then
    # nixos/nix links its account databases into the immutable Nix store.
    for account_file in passwd group shadow gshadow; do
      if [ -L "/etc/$account_file" ]; then
        cp --dereference "/etc/$account_file" "/etc/$account_file.ci"
        mv "/etc/$account_file.ci" "/etc/$account_file"
      fi
    done
    useradd --create-home --home-dir "/home/$TEST_USER" --user-group \
      --shell "$(command -v bash)" "$TEST_USER"
  fi
  # Keep Nix store writes/builds privileged while the web stack runs unprivileged.
  if ! nix store ping --store daemon >/dev/null 2>&1; then
    nix-daemon --daemon >"$ARTIFACTS/nix-daemon.log" 2>&1 &
    DAEMON_PID=$!
    for attempt in {1..30}; do
      if nix store ping --store daemon >/dev/null 2>&1; then
        break
      fi
      sleep 1
    done
    nix store ping --store daemon
  fi
  chown -R "$TEST_USER:$TEST_USER" "$WORK"
  cd "$WORK/repo"
  setpriv --reuid="$TEST_USER" --regid="$TEST_USER" --init-groups \
    env HOME="/home/$TEST_USER" USER="$TEST_USER" \
    LOGNAME="$TEST_USER" NIX_REMOTE=daemon TMPDIR="$WORK/tmp" \
    TMP="$WORK/tmp" TEMP="$WORK/tmp" TEMPDIR="$WORK/tmp" NIX_BUILD_TOP="$WORK/tmp" \
    bash "$TEST" 2>&1 | tee "$ARTIFACTS/test.log"
else
  cd "$WORK/repo"
  bash "$TEST" 2>&1 | tee "$ARTIFACTS/test.log"
fi
