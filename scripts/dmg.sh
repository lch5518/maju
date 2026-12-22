#!/usr/bin/env bash
# Maju.dmg 패키징 — Developer ID 서명 빌드 + DMG 생성 + Apple 공증(notarytool) + Staple + SHA-256.
#
# 사용:
#   MAJU_SIGN_IDENTITY="Developer ID Application: … (TEAMID)" \
#   MAJU_NOTARY_PROFILE="maju-notary" \
#   scripts/dmg.sh
#
# 옵션:
#   MAJU_SKIP_NOTARIZE=1    공증/staple 생략 (로컬 DMG 레이아웃 점검용)
#   MAJU_VERSION=0.1.1      버전 재정의 (기본: VERSION 파일)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DIST="${MAJU_DIST:-$ROOT/dist}"
VERSION="${MAJU_VERSION:-$(tr -d '[:space:]' < VERSION 2>/dev/null || echo 0.1.0)}"
IDENTITY="${MAJU_SIGN_IDENTITY:-}"
NOTARY_PROFILE="${MAJU_NOTARY_PROFILE:-}"
SKIP_NOTARIZE="${MAJU_SKIP_NOTARIZE:-0}"

say() { printf '\033[1m▸ %s\033[0m\n' "$*"; }

if [[ -z "$IDENTITY" ]]; then
  echo "오류: MAJU_SIGN_IDENTITY 환경 변수에 Developer ID Application 인증서 이름을 지정하세요." >&2
  echo "  확인: security find-identity -v -p codesigning" >&2
  exit 1
fi
if [[ "$IDENTITY" == "-" ]]; then
  echo "오류: 공개 배포용 DMG는 ad-hoc(-) 대신 Developer ID Application 서명이 필요합니다." >&2
  exit 1
fi
if [[ "$SKIP_NOTARIZE" != "1" && -z "$NOTARY_PROFILE" ]]; then
  echo "오류: MAJU_NOTARY_PROFILE 환경 변수에 xcrun notarytool 키체인 프로필 이름을 지정하세요." >&2
  echo "  등록: xcrun notarytool store-credentials \"maju-notary\" --apple-id <이메일> --team-id <TEAMID> --password <앱 전용 암호>" >&2
  exit 1
fi

say "1/4 Maju.app 릴리스 빌드 및 Developer ID 서명 (v$VERSION)"
MAJU_VERSION="$VERSION" MAJU_SIGN_IDENTITY="$IDENTITY" MAJU_DIST="$DIST" scripts/package.sh

APP="$DIST/Maju.app"
DMG_NAME="Maju-${VERSION}-arm64.dmg"
DMG="$DIST/$DMG_NAME"
SHA_FILE="${DMG}.sha256"

say "2/4 DMG 생성 및 서명: $DMG"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Maju.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG" "$SHA_FILE"
hdiutil create -volname "Maju" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
codesign --verify --verbose=2 "$DMG"

if [[ "$SKIP_NOTARIZE" == "1" ]]; then
  say "3/4 공증 생략 (MAJU_SKIP_NOTARIZE=1)"
else
  say "3/4 Apple 공증 제출 및 대기 (프로필: $NOTARY_PROFILE)"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  say "공증 티켓 첨부(staple) 및 Gatekeeper 검증"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl -a -t open --context context:primary-signature -vvv "$DMG"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl -a -vvv -t exec "$APP"
fi

say "4/4 SHA-256 생성: $SHA_FILE"
(cd "$DIST" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")
cat "$SHA_FILE"
say "완료: $DMG ($(du -h "$DMG" | awk '{print $1}'))"
