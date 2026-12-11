#!/usr/bin/env bash
# Runs the apps' wire tests of the module's own schema, each on a copy in a temporary folder: Swift (integration/swift,
# swift test) here, where the servers' Linux runs it, and on the Mac given, where the apps' Foundation does; Kotlin
# (integration/kotlin, ./gradlew test) here. Each prints "ran and passed", "FAILED" or "NOT RUN"; the exit is non-zero
# unless every one ran and passed. Before them it runs the module's test that the projects hold what the module writes
# now. It is run from Linux: on a Mac the Linux run is NOT RUN.
#
#   ./integration.sh [MAC]    MAC: the ssh host of a Mac that runs Swift
set -uo pipefail

root=$(cd "$(dirname "$0")" && pwd)
mac=${1:-}
failed=0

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

# the integration project of $1 with the fixture beside it, as the repository lays them out
copy() { tar -C "$root" --exclude .build --exclude .gradle --exclude .kotlin --exclude build -cf - "integration/$1" integration/wire.json; }

# what one run of integration/swift printed, under the name of where it ran
swift_result() { # name, output file, why nothing ran
  # Swift Testing's last line; XCTest's "Executed 0 tests" alone would exit 0 too
  if ran=$(grep -E 'Test run with 4 tests in 1 suite passed' "$2"); then
    result "$1" passed "${ran#*✔ }"
  elif [ -s "$2" ]; then
    why "$2"
    result "$1" failed "the 4 wire tests did not all run and pass"
  else
    result "$1" not-run "$3"
  fi
}

PATH=$HOME/.local/share/swiftly/bin:$PATH
out=$(mktemp)
if ! command -v swift >/dev/null; then
  result generated not-run "no swift here"
elif (cd "$root" && swift test --filter theIntegrationProjectsHoldWhatTheModuleWritesNow) >"$out" 2>&1 &&
  grep -Eq 'Test run with 1 test in .* passed' "$out"; then
  result generated passed "integration/ holds what the module writes now"
else
  why "$out"
  result generated failed "integration/ is stale, or the module's test of it did not run"
fi
: >"$out"
if command -v swift >/dev/null; then
  dir=$(mktemp -d)
  if copy swift | tar -C "$dir" -xf -; then
    (cd "$dir/integration/swift" && swift test) >"$out" 2>&1
  else
    echo "error: integration/swift could not be copied" >"$out"
  fi
  rm -rf "$dir"
fi
swift_result "swift ($(uname))" "$out" "no swift here"
if [ "$(uname)" != Darwin ]; then
  : >"$out"
  if [ -n "$mac" ] && dir=$(ssh "$mac" 'command -v swift >/dev/null && mktemp -d'); then
    copy swift | ssh "$mac" "tar -C '$dir' -xf - && cd '$dir/integration/swift' && swift test" >"$out" 2>&1
    ssh "$mac" "rm -rf '$dir'"
  fi
  swift_result "swift (Darwin)" "$out" "no Mac given that has swift (./integration.sh <ssh host>)"
else
  result "swift (Linux)" not-run "this is a Mac; run ./integration.sh <this Mac's ssh host> from Linux"
fi
rm -f "$out"

if command -v java >/dev/null; then
  dir=$(mktemp -d)
  copy kotlin | tar -C "$dir" -xf -
  out=$(cd "$dir/integration/kotlin" && ./gradlew test --console=plain 2>&1)
  if grep -q 'tests="4" skipped="0" failures="0" errors="0"' "$dir/integration/kotlin/build/test-results/test/TEST-app.api.ApiWireTest.xml" 2>/dev/null; then
    result kotlin passed "4 tests ran, 0 failed"
  else
    grep -E 'FAILED|AssertionError|e: ' <<<"$out" | head -20
    # what each failing test wanted and got is in the report alone
    grep -ho '<failure message="[^"]*"' "$dir"/integration/kotlin/build/test-results/test/*.xml 2>/dev/null | head -20
    result kotlin failed "the 4 wire tests did not all run and pass"
  fi
  rm -rf "$dir"
else
  result kotlin not-run "no java here"
fi
exit $failed
