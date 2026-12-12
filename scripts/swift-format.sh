#!/usr/bin/env bash
set -euo pipefail
usage="usage: scripts/swift-format.sh lint|format"
[ $# -eq 1 ] || { echo "$usage" >&2; exit 2; }
mode=$1
cd "$(dirname "$0")/.."
files=()
# a read loop, not mapfile: a Mac's bash is 3.2
while IFS= read -r file; do files+=("$file"); done < <(find Package.swift Sources Tests integration/swift/Package.swift integration/swift/Tests/ServerTests integration/swift/Tests/AppTests/APIClientTests.swift integration/reduced -name '*.swift' -not -name '*.generated.swift' -not -path '*/.build/*' | sort)
# the Xcode toolchain's on a Mac, swift.org's (swiftly) on Linux
if command -v xcrun >/dev/null; then format=(xcrun swift-format); else format=(swift-format); fi
case $mode in
  lint) "${format[@]}" lint --strict --parallel "${files[@]}" ;;
  format) "${format[@]}" format --in-place --parallel "${files[@]}" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
