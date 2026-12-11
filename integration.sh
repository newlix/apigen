#!/usr/bin/env bash
# Runs the apps' wire tests of the module's own schema, each on a copy in a temporary folder: Swift (integration/swift,
# swift test) here, where the servers' Linux runs it, and on the Mac given, where the apps' Foundation does; Kotlin
# (integration/kotlin, ./gradlew test) here. Each prints "ran and passed", "FAILED" or "NOT RUN"; the exit is non-zero
# unless every one ran and passed. Before them it runs the module's test that the projects hold what the module writes
# now. Every swift test runs with SWIFTRPC_UPDATE unset: this checks integration/ and never rewrites it.
#
#   ./integration.sh MAC    MAC: the ssh host of a Mac that runs Swift
set -uo pipefail

[ $# -eq 1 ] || { echo "usage: ./integration.sh <ssh host of a Mac that runs Swift>" >&2; exit 2; }
[ "$(uname)" = Linux ] || { echo "./integration.sh runs from Linux, where it tests the servers' Swift; this is $(uname)" >&2; exit 2; }
root=$(cd "$(dirname "$0")" && pwd)
mac=$1
failed=0

# What Tests/SwiftRPCTests/WireFixture.swift writes into the apps' test files; the module's test
# theAppsTestFilesHoldWhatIntegrationShLooksFor fails when one of these is no longer so.
wire_tests=4
kotlin_report=TEST-app.api.ApiWireTest.xml

# every run's output file and copy is under $work; $remote is the Mac's folder once it is made
work=$(mktemp -d)
remote=""
cleanup() {
  rm -rf "$work"
  [ -z "$remote" ] || ssh "$mac" "rm -rf '$remote'"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

result() { # language, what happened (passed, failed, not-run), what ran
  case $2 in
    passed) echo "$1: ran and passed: $3 (${SECONDS}s)" ;;
    failed) echo "$1: FAILED: $3 (${SECONDS}s)"; failed=1 ;;
    *) echo "$1: NOT RUN: $3"; failed=1 ;;
  esac
  SECONDS=0
}

# a failed run's lines that say why: each failing test, its message and values (↳), a compiler's error
why() { grep -E '✘|↳|error:' "$1" | head -60; }

# the integration project of $1 with the fixture beside it, as the repository lays them out: a tar stream
copy() { tar -C "$root" --exclude .build --exclude .gradle --exclude .kotlin --exclude build -cf - "integration/$1" integration/wire.json; }

# what one run of integration/swift that started printed, under the name of where it ran
swift_result() { # name, the run's output file
  local ran
  # Swift Testing's last line; XCTest's "Executed 0 tests" alone would exit 0 too
  if ran=$(grep -E "Test run with $wire_tests tests in 1 suite passed" "$2"); then
    result "$1" passed "${ran#*✔ }"
  else
    why "$2"
    result "$1" failed "the $wire_tests wire tests did not all run and pass"
  fi
}

PATH=$HOME/.local/share/swiftly/bin:$PATH
if ! command -v swift >/dev/null; then
  result generated not-run "no swift here"
  result "swift (Linux)" not-run "no swift here"
else
  if (cd "$root" && env -u SWIFTRPC_UPDATE swift test --filter theIntegrationProjectsHoldWhatTheModuleWritesNow) >"$work/generated.out" 2>&1 &&
    grep -Eq 'Test run with 1 test in .* passed' "$work/generated.out"; then
    result generated passed "integration/ holds what the module writes now"
  else
    why "$work/generated.out"
    result generated failed "integration/ is stale, or the module's test of it did not run"
  fi
  if mkdir "$work/linux" && copy swift | tar -C "$work/linux" -xf -; then
    (cd "$work/linux/integration/swift" && env -u SWIFTRPC_UPDATE swift test) >"$work/linux.out" 2>&1
    swift_result "swift (Linux)" "$work/linux.out"
  else
    result "swift (Linux)" failed "integration/swift could not be copied"
  fi
fi

if remote=$(ssh "$mac" 'command -v swift >/dev/null && mktemp -d'); then
  copy swift |
    ssh "$mac" "tar -C '$remote' -xf - && cd '$remote/integration/swift' && env -u SWIFTRPC_UPDATE swift test" >"$work/darwin.out" 2>&1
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
  if grep -q "tests=\"$wire_tests\" skipped=\"0\" failures=\"0\" errors=\"0\"" "$reports/$kotlin_report" 2>/dev/null; then
    result kotlin passed "$wire_tests tests ran, 0 failed"
  else
    grep -E 'FAILED|AssertionError|e: ' "$work/kotlin.out" | head -20
    # what each failing test wanted and got is in the report alone
    grep -ho '<failure message="[^"]*"' "$reports"/*.xml 2>/dev/null | head -20
    result kotlin failed "the $wire_tests wire tests did not all run and pass"
  fi
fi
exit $failed
