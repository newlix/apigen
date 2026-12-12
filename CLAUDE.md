# OneRPC

## On macOS

- Nothing is edited, gated or committed on the Mac: `scripts/gate.sh <mac-ssh-host>` runs on Linux and refuses to
  start elsewhere.
- The gate's `apps` step copies `integration/swift` and `integration/reduced` to the Mac it is given, runs
  `swift test` in the first and `swift build` in the second there over ssh, and removes the copy: the apps'
  Foundation is the Mac's, and a wire test can pass on Linux and fail there.
