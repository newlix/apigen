#!/usr/bin/env bash
# The gate: swift-format, the build with every warning an error, and the tests, each its own step; a failing step
# prints its output and the gate stops there. It prints "gate: ok". The apps' wire tests are ./integration.sh.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
PATH=$HOME/.local/share/swiftly/bin:$PATH
logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT
step=setup
exec 3>&1
trap '{ cat "$logs/$step.log" 2>/dev/null || true; echo "gate: failed at $step"; } >&3' ERR

run() {
  step=$1
  shift
  SECONDS=0
  "$@" >"$logs/$step.log" 2>&1
  echo "$step: ok (${SECONDS}s)"
}

# swift test exits 0 when no test ran; a step that ran none fails
tests() {
  swift test --skip-build
  grep -Eq 'Test run with [1-9][0-9]* tests? in .* passed' "$logs/$step.log" || { echo "no test ran"; return 1; }
}

run format scripts/swift-format.sh lint Package.swift Sources Tests
run build swift build --build-tests
run test tests
echo "gate: ok"
