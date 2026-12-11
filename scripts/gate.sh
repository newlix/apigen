#!/usr/bin/env bash
# The gate: swift-format, the build with every warning an error, the tests, and the apps' wire tests
# (./integration.sh), each its own step; a failing step prints its output and the gate stops there. It prints
# "gate: ok".
#
#   scripts/gate.sh MAC    MAC: the ssh host of a Mac that runs Swift
set -Eeuo pipefail
[ $# -eq 1 ] || { echo "usage: scripts/gate.sh <ssh host of a Mac that runs Swift>" >&2; exit 2; }
mac=$1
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

# an acceptance test goes in and reads back through the public API alone, as a repository that uses the module does
acceptance() {
  if grep -rn '@testable' Tests/AcceptanceTests; then
    echo "Tests/AcceptanceTests imports with @testable: a test that needs what is not public is a unit test, in Tests/SwiftRPCTests"
    return 1
  fi
}

run format scripts/swift-format.sh lint
run acceptance acceptance
run build swift build --build-tests
run test tests
run apps ./integration.sh "$mac"
echo "gate: ok"
