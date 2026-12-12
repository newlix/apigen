#!/usr/bin/env bash
set -euo pipefail
[ $# -eq 1 ] || { echo "usage: scripts/gate.sh <ssh host of a Mac that runs Swift>" >&2; exit 2; }
[ "$(uname)" = Linux ] || { echo "scripts/gate.sh runs from Linux and tests on the Mac over ssh; this is $(uname)" >&2; exit 2; }
mac=$1
cd "$(dirname "$0")/.."
PATH=$HOME/.local/share/swiftly/bin:$PATH

run() {
  local step=$1 output began=$SECONDS
  shift
  if output=$("$@" 2>&1); then
    echo "$step: ok ($((SECONDS - began))s)"
  else
    printf '%s\n' "$output"
    fail "$step"
  fi
}

fail() {
  case $1 in
    format) echo "gate: failed at format: run scripts/swift-format.sh format" ;;
    *) echo "gate: failed at $1" ;;
  esac
  exit 1
}

# before any step, so a Mac that is off costs seconds and not the steps before apps
reached() {
  ssh -o BatchMode=yes -o ConnectTimeout=5 "$mac" true && return
  echo "gate: the Mac \"$mac\" is not reached by ssh: check that it is on, that \"$mac\" is its ssh host name, and that its key needs no passphrase typed (ssh -o BatchMode=yes $mac true)"
  exit 1
}

# swift test exits 0 when no test ran. A failing run prints what integration.sh's swift_why prints of one.
tests() {
  local output lines status=0
  output=$(env -u ONERPC_UPDATE swift test --skip-build 2>&1) || status=$?
  lines=$(grep -E '✘|↳|error:|Test run with' <<<"$output" | head -60)
  if [ -n "$lines" ]; then printf '%s\n' "$lines"; else tail -n 20 <<<"$output"; fi
  [ "$status" -eq 0 ] || return "$status"
  if grep -q 'Test run with 0 tests' <<<"$output"; then
    echo "a test target ran no test"
    return 1
  fi
  grep -Eq 'Test run with [1-9][0-9]* tests? in .* passed' <<<"$output" || { echo "no test ran"; return 1; }
}

acceptance() {
  if grep -rn '@testable' Tests/AcceptanceTests; then
    echo "Tests/AcceptanceTests imports with @testable: a test that needs what is not public is a unit test, in Tests/OneRPCTests"
    return 1
  fi
}

reached
run format scripts/swift-format.sh lint
run acceptance acceptance
run build swift build --build-tests
run test tests
# its steps are printed as each ends
began=$SECONDS
./integration.sh "$mac" 2>&1 | sed -u 's/^/  /' || fail apps
echo "apps: ok ($((SECONDS - began))s)"
echo "gate: ok"
