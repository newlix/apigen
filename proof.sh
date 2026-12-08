#!/usr/bin/env bash
# Runs the generated wire tests of the module's own types in each language apigen writes: Go (go test), Swift
# (proof/swift, swift test) and Kotlin (proof/kotlin, ./gradlew test), the last two on a copy in a temporary folder.
# A language is proven only when its tests ran and passed; one that did not run is NOT PROVEN, and the exit is non-zero.
#
#   ./proof.sh [MAC]    MAC: the ssh host of a Mac that runs Swift, when this machine has no swift
set -uo pipefail

root=$(cd "$(dirname "$0")" && pwd)
mac=${1:-}
failed=0

result() { # language, whether it passed, what ran
  if [ "$2" = yes ]; then echo "$1: proven: $3"; else echo "$1: NOT PROVEN: $3"; failed=1; fi
}

# the proof project of $1 with the fixture beside it, as the repository lays them out
copy() { tar -C "$root" --exclude .build --exclude .gradle --exclude .kotlin --exclude build -cf - "proof/$1" proof/wire.json; }

if out=$(cd "$root" && go test -count=1 ./... 2>&1); then
  result go yes "$(tail -1 <<<"$out")"
else
  echo "$out"
  result go no "go test failed"
fi

out=$(mktemp)
if command -v swift >/dev/null && [ "$(uname)" = Darwin ]; then
  dir=$(mktemp -d)
  copy swift | tar -C "$dir" -xf - && (cd "$dir/proof/swift" && swift test) >"$out" 2>&1
  rm -rf "$dir"
elif [ -n "$mac" ] && dir=$(ssh "$mac" 'command -v swift >/dev/null && mktemp -d'); then
  copy swift | ssh "$mac" "tar -C '$dir' -xf - && cd '$dir/proof/swift' && swift test" >"$out" 2>&1
  ssh "$mac" "rm -rf '$dir'"
fi
# Swift Testing's last line; XCTest's "Executed 0 tests" alone would exit 0 too
if ran=$(grep -E 'Test run with 2 tests in 1 suite passed' "$out"); then
  result swift yes "${ran#*✔ }"
elif [ -s "$out" ]; then
  grep -E '✘|error:' "$out" | head -20
  result swift no "the 2 generated tests did not all run and pass"
else
  result swift no "no swift here, and no Mac given that has it (./proof.sh <ssh host>)"
fi
rm -f "$out"

if command -v java >/dev/null; then
  dir=$(mktemp -d)
  copy kotlin | tar -C "$dir" -xf -
  out=$(cd "$dir/proof/kotlin" && ./gradlew test --console=plain 2>&1)
  if grep -q 'tests="2" skipped="0" failures="0" errors="0"' "$dir/proof/kotlin/build/test-results/test/TEST-app.api.ApiWireTest.xml" 2>/dev/null; then
    result kotlin yes "2 tests ran, 0 failed"
  else
    grep -E 'FAILED|AssertionError|e: ' <<<"$out" | head -20
    result kotlin no "the 2 generated tests did not all run and pass"
  fi
  rm -rf "$dir"
else
  result kotlin no "no java here"
fi
exit $failed
