#!/usr/bin/env bash
# 화면 검수용 격리 데모를 실행합니다.
# - 사용자 앱(app.maru.Maru)과 다른 번들 식별자 app.maru.Maru.uidemo 로 .build/ui-demo/MajuUIDemo.app 을 만듭니다.
# - --ui-demo 로 실행: 합성 대본·합성 입력·합성 번역만 쓰고 마이크·네트워크·Keychain·모델 파일·사용자 설정을 건드리지 않습니다.
#   설정 변경은 메모리에만 남고, 메뉴 막대 아이콘도 넣지 않습니다.
# 사용: scripts/ui-demo.sh [--demo-* 인자…]
#   MARU_DEMO_FROM=dist/Maju.app 이면 디버그 빌드 대신 패키지한 릴리스 앱으로 데모 번들을 만듭니다.
#   예) scripts/ui-demo.sh --demo-appearance=light --demo-size=560x720 --demo-scope=2 --demo-overlay
#   값은 꼭 '=' 로 붙여 쓰세요. 낱개 인자는 AppKit 이 열 파일로 보고 첫 창을 열지 않습니다.
# 인자 목록은 Sources/Maru/LaunchOptions.swift 를 보세요.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=.build/ui-demo/MajuUIDemo.app
DOMAIN=app.maru.Maru.uidemo
# MARU_DEMO_REUSE=1 이면 이미 만든 데모 번들을 그대로 씁니다 (scripts/ui-shots.sh).
SAVED_STATE="$HOME/Library/Saved Application State/$DOMAIN.savedState"
ARGS=(--ui-demo "$@")
if [[ "${MARU_DEMO_REUSE:-0}" == 1 && -x "$APP/Contents/MacOS/Maju" ]]; then
  defaults delete "$DOMAIN" >/dev/null 2>&1 || true
  rm -rf "$SAVED_STATE"
  exec "$APP/Contents/MacOS/Maju" "${ARGS[@]}"
fi
if [[ -n "${MARU_DEMO_FROM:-}" ]]; then
  # 패키지한 릴리스 앱(scripts/package.sh 결과)의 실행 파일·프레임워크를 그대로 쓰고 번들 식별자만 바꿉니다.
  # 화면 검수를 실제 배포 바이너리(같은 SDK 기록, 같은 최적화)로 하기 위함입니다.
  [[ -x "$MARU_DEMO_FROM/Contents/MacOS/Maju" ]] || { echo "오류: $MARU_DEMO_FROM 에 실행 파일이 없습니다" >&2; exit 1; }
  rm -rf "$APP"
  mkdir -p "$(dirname "$APP")"
  ditto "$MARU_DEMO_FROM" "$APP"
  # 데모의 표시 이름은 아래 Info.plist가 정합니다.
  rm -f "$APP"/Contents/Resources/{ko,en}.lproj/InfoPlist.strings
else
  # 실제 SDK 버전(예: 27.2)을 실행 파일에 적어 macOS 27 모양으로 그려지게 합니다 (scripts/sdk-link-flags.sh).
  read -r -a LINK <<<"$(scripts/sdk-link-flags.sh | tr '\n' ' ')"
  swift build "${LINK[@]}" >/dev/null
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
  cp .build/debug/Maju "$APP/Contents/MacOS/Maju"
  cp -R .build/debug/whisper.framework "$APP/Contents/Frameworks/"
  install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/Maju" 2>/dev/null
  sed -e 's/__VERSION__/ui-demo/' -e 's/__BUILD__/0/' scripts/Info.plist > "$APP/Contents/Info.plist"
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $DOMAIN" \
  -c "Set :CFBundleName Maju UI Demo" -c "Set :CFBundleDisplayName Maju UI Demo" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
# 이전 데모 실행이 남긴 창 위치와 창 상태(데모 전용 도메인)만 지웁니다.
defaults delete "$DOMAIN" >/dev/null 2>&1 || true
rm -rf "$SAVED_STATE"
[[ "${MARU_DEMO_PREPARE_ONLY:-0}" == 1 ]] && exit 0
exec "$APP/Contents/MacOS/Maju" "${ARGS[@]}"
