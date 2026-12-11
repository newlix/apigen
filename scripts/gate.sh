#!/usr/bin/env bash
set -euo pipefail
[ $# -eq 1 ] || { echo "usage: scripts/gate.sh <ssh host of a Mac that runs Swift>" >&2; exit 2; }
mac=$1
cd "$(dirname "$0")/.."
PATH=$HOME/.local/share/swiftly/bin:$PATH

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

# swift test exits 0 when no test ran
tests() {
  local output status=0
  output=$(env -u SWIFTRPC_UPDATE swift test --skip-build 2>&1) || status=$?
  printf '%s\n' "$output"
  [ "$status" -eq 0 ] || return "$status"
  if grep -q 'Test run with 0 tests' <<<"$output"; then
    echo "a test target ran no test"
    return 1
  fi
  grep -Eq 'Test run with [1-9][0-9]* tests? in .* passed' <<<"$output" || { echo "no test ran"; return 1; }
}

acceptance() {
  if grep -rn '@testable' Tests/AcceptanceTests; then
    echo "Tests/AcceptanceTests imports with @testable: a test that needs what is not public is a unit test, in Tests/SwiftRPCTests"
    return 1
  fi
}

# a Swift test cannot see a default: a call that leaves the argument out compiles with one
access() {
  if grep -n 'case post(.*=' Sources/SwiftRPC/Config.swift; then
    echo "Method.post has an argument with a default: each method says its access, and its other arguments, where it is listed"
    return 1
  fi
  grep -q 'case post(name: String, input: String, output: String, access: Access)$' Sources/SwiftRPC/Config.swift ||
    { echo "Sources/SwiftRPC/Config.swift no longer declares Method.post as this check reads it; correct the check"; return 1; }
}

run format scripts/swift-format.sh lint
run acceptance acceptance
run access access
run build swift build --build-tests
run test tests
run apps ./integration.sh "$mac"
echo "gate: ok"
