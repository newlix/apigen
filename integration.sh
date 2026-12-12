#!/usr/bin/env bash
# Swift's tests run twice: here on Linux, as the servers run them, and on the Mac, whose Foundation the apps have.
set -uo pipefail

[ $# -eq 1 ] || { echo "usage: ./integration.sh <ssh host of a Mac that runs Swift>" >&2; exit 2; }
[ "$(uname)" = Linux ] || { echo "./integration.sh runs from Linux, where it tests the servers' Swift; this is $(uname)" >&2; exit 2; }
root=$(cd "$(dirname "$0")" && pwd)
mac=$1
failed=0

wire_tests=4
client_tests=10
kotlin_client_tests=11
server_tests=16
kotlin_reports=TEST-app.api
server_tests_file=Tests/ServerTests/APIServerTests.swift

work=$(mktemp -d)
remote=""
cleanup() {
  rm -rf "$work"
  [ -z "$remote" ] || ssh "$mac" "rm -rf '$remote'"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

result() {
  case $2 in
    passed) echo "$1: ran and passed: $3 (${SECONDS}s)" ;;
    failed) echo "$1: FAILED: $3 (${SECONDS}s)"; failed=1 ;;
    *) echo "$1: NOT RUN: $3"; failed=1 ;;
  esac
  SECONDS=0
}

why() {
  local lines
  lines=$(grep -E "$2" "$1" | head -60)
  if [ -n "$lines" ]; then printf '%s\n' "$lines"; else tail -n 20 "$1"; fi
}
swift_why() { why "$1" '✘|↳|error:|Test run with'; }

copy() { tar -C "$root" --exclude .build --exclude .gradle --exclude .kotlin --exclude build -cf - "integration/$1" integration/wire.json; }

swift_result() {
  local app server
  # Swift Testing's last line of each test target; XCTest's "Executed 0 tests" alone would exit 0 too
  if app=$(grep -E "Test run with $((wire_tests + client_tests)) tests in 2 suites passed" "$2") &&
    server=$(grep -E "Test run with $server_tests tests in 1 suite passed" "$2"); then
    result "$1" passed "${app#*✔ }; ${server#*✔ }"
  else
    swift_why "$2"
    result "$1" failed "the $wire_tests wire tests, the $client_tests client tests and the $server_tests server tests did not all run and pass"
  fi
}

PATH=$HOME/.local/share/swiftly/bin:$PATH
if ! command -v swift >/dev/null; then
  result generated not-run "no swift here"
  result "swift (Linux)" not-run "no swift here"
  result "swift (missing conformance)" not-run "no swift here"
else
  if (cd "$root" && env -u ONERPC_UPDATE swift test --filter theIntegrationProjectsHoldWhatTheModuleWritesNow) >"$work/generated.out" 2>&1 &&
    grep -Eq 'Test run with 1 test in .* passed' "$work/generated.out"; then
    result generated passed "integration/ holds what the module writes now"
  else
    swift_why "$work/generated.out"
    result generated failed "integration/ is stale, or the module's test of it did not run"
  fi
  if mkdir "$work/linux" && copy swift | tar -C "$work/linux" -xf -; then
    (cd "$work/linux/integration/swift" && env -u ONERPC_UPDATE swift test) >"$work/linux.out" 2>&1
    swift_result "swift (Linux)" "$work/linux.out"
    # in the copy just built, each of the tests' handlers loses one method's function and their failure its body(of:)
    sed -i -e 's/^  func putDraft(/  func putDraftOfAnotherName(/' -e 's/^  func putNote(/  func putNoteOfAnotherName(/' \
      -e 's/^  static func body(of unanswered/  static func bodyOfAnotherName(of unanswered/' \
      "$work/linux/integration/swift/$server_tests_file"
    if (cd "$work/linux/integration/swift" && swift build --build-tests) >"$work/unhandled.out" 2>&1; then
      result "swift (missing conformance)" failed "handlers with no function for a method, and a failure with no body(of:), compiled"
    elif grep -q "does not conform to protocol 'APISignedOutHandler'" "$work/unhandled.out" &&
      grep -q "does not conform to protocol 'APISignedInHandler'" "$work/unhandled.out" &&
      grep -q "does not conform to protocol 'APIFailure'" "$work/unhandled.out"; then
      result "swift (missing conformance)" passed "a handler with no function for a method, or a failure with no body for an unanswered request, does not compile"
    else
      swift_why "$work/unhandled.out"
      result "swift (missing conformance)" failed "the build failed, and not with all three of: APISignedOutHandler, APISignedInHandler and APIFailure not conformed to"
    fi
  else
    result "swift (Linux)" failed "integration/swift could not be copied"
    result "swift (missing conformance)" not-run "integration/swift could not be copied"
  fi
fi

if remote=$(ssh "$mac" 'command -v swift >/dev/null && mktemp -d'); then
  copy swift |
    ssh "$mac" "tar -C '$remote' -xf - && cd '$remote/integration/swift' && env -u ONERPC_UPDATE swift test" >"$work/darwin.out" 2>&1
  swift_result "swift (Darwin)" "$work/darwin.out"
else
  remote=""
  result "swift (Darwin)" not-run "$mac is not reached by ssh or has no swift"
fi

if ! command -v java >/dev/null; then
  result kotlin not-run "no java here"
elif ! { mkdir "$work/kotlin" && copy kotlin | tar -C "$work/kotlin" -xf -; }; then
  result kotlin failed "integration/kotlin could not be copied"
else
  (cd "$work/kotlin/integration/kotlin" && ./gradlew test --console=plain) >"$work/kotlin.out" 2>&1
  reports=$work/kotlin/integration/kotlin/build/test-results/test
  if grep -q "tests=\"$wire_tests\" skipped=\"0\" failures=\"0\" errors=\"0\"" "$reports/$kotlin_reports.ApiWireTest.xml" 2>/dev/null &&
    grep -q "tests=\"$kotlin_client_tests\" skipped=\"0\" failures=\"0\" errors=\"0\"" "$reports/$kotlin_reports.ApiClientTest.xml" 2>/dev/null; then
    result kotlin passed "$wire_tests wire tests and $kotlin_client_tests client tests ran, 0 failed"
  else
    why "$work/kotlin.out" 'FAILED|AssertionError|e: |What went wrong'
    # what each failing test wanted and got, and how many tests each class ran, are in the reports alone
    grep -ho -e '<failure message="[^"]*"' -e '<testsuite name="[^"]*" tests="[^"]*"' "$reports"/*.xml 2>/dev/null | head -20
    result kotlin failed "the $wire_tests wire tests and the $kotlin_client_tests client tests did not all run and pass"
  fi
fi
exit $failed
