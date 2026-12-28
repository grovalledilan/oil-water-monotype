#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

if xcode-select -p 2>/dev/null | grep -q "Xcode.app"; then
  swift test
else
  # macOS with CommandLineTools only: link Swift Testing framework explicitly
  CLT_FRAMEWORKS="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
  CLT_LIB="/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
  swift test \
    --enable-swift-testing \
    --disable-xctest \
    -Xswiftc -F -Xswiftc "$CLT_FRAMEWORKS" \
    -Xlinker -F -Xlinker "$CLT_FRAMEWORKS" \
    -Xlinker -rpath -Xlinker "$CLT_FRAMEWORKS" \
    -Xlinker -rpath -Xlinker "$CLT_LIB"
fi
