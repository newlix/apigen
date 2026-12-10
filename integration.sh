#!/usr/bin/env bash
# Runs the wire tests of the module's own types in each language apigen writes: Go (go test), Swift
# (integration/swift, swift test) and Kotlin (integration/kotlin, ./gradlew test), the last two on a copy in a
# temporary folder. Each language prints "ran and passed", "FAILED" or "NOT RUN"; the exit is non-zero unless all
# three ran and passed.
#
#   ./integration.sh [MAC]    MAC: the ssh host of a Mac that runs Swift, when this machine has no swift
set -uo pipefail

root=$(cd "$(dirname "$0")" && pwd)
mac=${1:-}
failed=0

result() { # language, what happened (passed, failed, not-run), what ran
  case $2 in
    passed) echo "$1: ran and passed: $3" ;;
    failed) echo "$1: FAILED: $3"; failed=1 ;;
    *) echo "$1: NOT RUN: $3"; failed=1 ;;
  esac
}

# the integration project of $1 with the fixture beside it, as the repository lays them out
copy() { tar -C "$root" --exclude .build --exclude .gradle --exclude .kotlin --exclude build -cf - "integration/$1" integration/wire.json; }

if out=$(cd "$root" && go test -count=1 ./... 2>&1); then
  result go passed "$(tail -1 <<<"$out")"
else
  echo "$out"
  result go failed "go test failed"
fi

out=$(mktemp)
if command -v swift >/dev/null && [ "$(uname)" = Darwin ]; then
  dir=$(mktemp -d)
  copy swift | tar -C "$dir" -xf - && (cd "$dir/integration/swift" && swift test) >"$out" 2>&1
  rm -rf "$dir"
elif [ -n "$mac" ] && dir=$(ssh "$mac" 'command -v swift >/dev/null && mktemp -d'); then
  copy swift | ssh "$mac" "tar -C '$dir' -xf - && cd '$dir/integration/swift' && swift test" >"$out" 2>&1
  ssh "$mac" "rm -rf '$dir'"
fi
# Swift Testing's last line; XCTest's "Executed 0 tests" alone would exit 0 too
if ran=$(grep -E 'Test run with 4 tests in 1 suite passed' "$out"); then
  result swift passed "${ran#*✔ }"
elif [ -s "$out" ]; then
  grep -E '✘|error:' "$out" | head -20
  result swift failed "the 4 wire tests did not all run and pass"
else
  result swift not-run "no swift here, and no Mac given that has it (./integration.sh <ssh host>)"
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
    result kotlin failed "the 4 wire tests did not all run and pass"
  fi
  rm -rf "$dir"
else
  result kotlin not-run "no java here"
fi
exit $failed
