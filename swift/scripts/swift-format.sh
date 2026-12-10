#!/usr/bin/env bash
# swift-format over the Swift files under the given folders, with the repo's .swift-format: `lint` (the gate) or
# `format` (rewrites in place).
set -euo pipefail
usage="usage: swift/scripts/swift-format.sh lint|format <folder>..."
[ $# -ge 2 ] || { echo "$usage" >&2; exit 2; }
mode=$1
shift
files=()
# a read loop, not mapfile: a Mac's bash is 3.2
while IFS= read -r file; do files+=("$file"); done < <(find "$@" -name '*.swift' -not -path '*/.build/*' | sort)
[ ${#files[@]} -gt 0 ] || { echo "swift/scripts/swift-format.sh: no Swift file under $*" >&2; exit 1; }
# the Xcode toolchain's on a Mac, swift.org's (swiftly) on Linux
if command -v xcrun >/dev/null; then format=(xcrun swift-format); else format=(swift-format); fi
case $mode in
  lint) "${format[@]}" lint --strict --parallel "${files[@]}" ;;
  format) "${format[@]}" format --in-place --parallel "${files[@]}" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
