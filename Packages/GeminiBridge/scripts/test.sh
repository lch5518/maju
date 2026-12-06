#!/bin/zsh
# Runs GeminiBridge tests. With only Command Line Tools selected, SwiftPM does not
# find the Swift Testing macro plugin on its own, so it is loaded explicitly.
set -euo pipefail
cd "${0:A:h}/.."
plugin="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ "$(xcode-select -p 2>/dev/null)" == /Library/Developer/CommandLineTools* && -f "$plugin" ]]; then
  exec swift test -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
fi
exec swift test "$@"
