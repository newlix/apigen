#!/usr/bin/env bash
# swift-format over the module's Swift files, with the repo's .swift-format: `lint` (the gate) or `format` (rewrites
# in place). The integration projects' files are generated, and are not formatted.
set -euo pipefail
usage="usage: scripts/swift-format.sh lint|format"
[ $# -eq 1 ] || { echo "$usage" >&2; exit 2; }
mode=$1
cd "$(dirname "$0")/.."
files=()
# a read loop, not mapfile: a Mac's bash is 3.2
while IFS= read -r file; do files+=("$file"); done < <(find Package.swift Sources Tests -name '*.swift' -not -path '*/.build/*' | sort)
# the Xcode toolchain's on a Mac, swift.org's (swiftly) on Linux
if command -v xcrun >/dev/null; then format=(xcrun swift-format); else format=(swift-format); fi
case $mode in
  lint) "${format[@]}" lint --strict --parallel "${files[@]}" ;;
  format) "${format[@]}" format --in-place --parallel "${files[@]}" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
