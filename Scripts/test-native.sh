#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
devroot="$(xcode-select -p)"
frameworks="$devroot/Library/Developer/Frameworks"
if [[ -d "$frameworks/Testing.framework" ]]; then
  swift test --disable-xctest -Xswiftc -F -Xswiftc "$frameworks" \
    -Xlinker -F -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$devroot/Library/Developer/usr/lib" "$@"
else
  swift test --disable-xctest "$@"
fi
