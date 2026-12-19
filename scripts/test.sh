#!/usr/bin/env bash
# 루트 테스트 실행. Command Line Tools 만 있는 환경에서는 Swift Testing 매크로 플러그인을 명시적으로 불러옵니다.
# 사용: scripts/test.sh [swift test 인자…]   예) scripts/test.sh --filter MajuCoreTests
set -euo pipefail
cd "$(dirname "$0")/.."
ARGS=()
PLUGIN="$(xcode-select -p 2>/dev/null)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$PLUGIN" ]]; then
  ARGS+=(-Xswiftc -load-plugin-library -Xswiftc "$PLUGIN")
fi
exec swift test ${ARGS[@]+"${ARGS[@]}"} "$@"
