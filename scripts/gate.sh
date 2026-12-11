#!/usr/bin/env bash
# The gate: swift-format, the build with every warning an error, the tests, and the apps' wire tests
# (./integration.sh), each its own step; a failing step prints its output and the gate stops there. It prints
# "gate: ok".
#
#   scripts/gate.sh MAC    MAC: the ssh host of a Mac that runs Swift
set -euo pipefail
[ $# -eq 1 ] || { echo "usage: scripts/gate.sh <ssh host of a Mac that runs Swift>" >&2; exit 2; }
mac=$1
cd "$(dirname "$0")/.."
PATH=$HOME/.local/share/swiftly/bin:$PATH

# one step: its name, then its command, whose output is printed only when it fails
run() {
  local step=$1 output
  shift
  SECONDS=0
  if output=$("$@" 2>&1); then
    echo "$step: ok (${SECONDS}s)"
  else
    printf '%s\n' "$output"
    echo "gate: failed at $step"
    exit 1
  fi
}

# swift test exits 0 when no test ran; a test target that ran none fails the step. SWIFTRPC_UPDATE is unset: the gate checks
# integration/ and never rewrites it.
tests() {
  local output status=0
  output=$(env -u SWIFTRPC_UPDATE swift test --skip-build 2>&1) || status=$?
  printf '%s\n' "$output"
  [ "$status" -eq 0 ] || return "$status"
  local ran
  ran=$(grep -Ec 'Test run with [1-9][0-9]* tests? in .* passed' <<<"$output") || true
  [ "$ran" -eq 2 ] || { echo "$ran test targets ran tests and passed, not the 2 the package has"; return 1; }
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
