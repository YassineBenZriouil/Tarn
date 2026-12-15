#!/bin/bash
# Runs the test suite with TARN_HOME in a temporary folder, so it never touches the real
# library. Extra arguments go to `swift test`; SCRATCH=<dir> moves the build folder.
# With only the Command Line Tools installed, the Swift Testing macro plugin, framework and
# runtime library live in folders the compiler and loader don't search, so point them there.
set -euo pipefail
cd "$(dirname "$0")/.."

TARN_HOME="$(mktemp -d)"
export TARN_HOME
trap 'rm -rf "$TARN_HOME"' EXIT

TOOLS="$(xcode-select -p)"
PLUGINS="$TOOLS/usr/lib/swift/host/plugins/testing"
FRAMEWORKS="$TOOLS/Library/Developer/Frameworks"
LIBS="$TOOLS/Library/Developer/usr/lib"
ARGS=(--scratch-path "${SCRATCH:-.build}")
if [ -d "$PLUGINS" ]; then ARGS+=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS"); fi
if [ -d "$FRAMEWORKS/Testing.framework" ]; then
    ARGS+=(-Xswiftc -F -Xswiftc "$FRAMEWORKS" -Xlinker -rpath -Xlinker "$FRAMEWORKS")
fi
if [ -f "$LIBS/lib_TestingInterop.dylib" ]; then ARGS+=(-Xlinker -rpath -Xlinker "$LIBS"); fi
# Not exec: the trap has to run afterwards.
swift test "${ARGS[@]}" "$@"
