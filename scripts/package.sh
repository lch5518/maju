#!/usr/bin/env bash
# Maru.app 패키징 — 재현 가능한 릴리스 빌드 + 번들 조립 + Hardened Runtime 서명.
#
# 사용:
#   scripts/package.sh                 # dist/Maru.app (ad-hoc 서명)
#   MARU_SIGN_IDENTITY="Developer ID Application: …" scripts/package.sh
#
# 재현성
#   - 버전/빌드 번호와 모든 파일 시각은 마지막 커밋(SOURCE_DATE_EPOCH)에서 유도
#   - 절대 경로 제거(-file-prefix-map), 디버그 심볼 제거(strip -S) 후 서명
#   - ad-hoc 서명은 타임스탬프가 없어 같은 입력이면 같은 서명이 나옵니다
#   - 같은 툴체인·SDK 에서 두 번 빌드해 실행 파일 SHA-256 이 같은지 `--verify-repro` 로 확인할 수 있습니다
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DIST="${MARU_DIST:-$ROOT/dist}"
APP="$DIST/Maru.app"
IDENTITY="${MARU_SIGN_IDENTITY:--}"
VERIFY_REPRO=0
[[ "${1:-}" == "--verify-repro" ]] && VERIFY_REPRO=1

export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct 2>/dev/null || echo 1767225600)}"
export ZERO_AR_DATE=1
VERSION="${MARU_VERSION:-$(cat VERSION 2>/dev/null || echo 0.1.0)}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
STAMP="$(date -u -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S)"

say() { printf '\033[1m▸ %s\033[0m\n' "$*"; }

for p in Packages/LocalKit/Package.swift Packages/GeminiBridge/Package.swift; do
  [[ -f "$p" ]] || { echo "오류: $p 가 없습니다. LocalKit/GeminiBridge 브랜치를 먼저 병합하세요." >&2; exit 1; }
done

build() {
  swift build -c release --arch arm64 --product Maru \
    -Xswiftc -file-prefix-map -Xswiftc "$ROOT=." \
    -Xcc -ffile-prefix-map="$ROOT=." >&2
  echo "$(swift build -c release --arch arm64 --show-bin-path)/Maru"
}

say "툴체인: $(swift --version 2>&1 | head -1)"
say "릴리스 빌드 (arm64, SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH)"
BIN="$(build)"
BIN_DIR="$(dirname "$BIN")"

say "번들 조립: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 0755 "$BIN" "$APP/Contents/MacOS/Maru"
strip -S "$APP/Contents/MacOS/Maru"
# 동적 프레임워크 포함 (예: LocalKit 의 whisper.framework 바이너리 타깃)
FRAMEWORKS=()
while IFS= read -r -d '' fw; do FRAMEWORKS+=("$fw"); done \
  < <(find "$BIN_DIR" -maxdepth 1 -name '*.framework' -print0 | sort -z)
if (( ${#FRAMEWORKS[@]} )); then
  mkdir -p "$APP/Contents/Frameworks"
  for fw in "${FRAMEWORKS[@]}"; do
    ditto --norsrc "$fw" "$APP/Contents/Frameworks/$(basename "$fw")"
  done
  if ! otool -l "$APP/Contents/MacOS/Maru" | grep -q '@executable_path/../Frameworks'; then
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$APP/Contents/MacOS/Maru"
  fi
fi
# SwiftPM 리소스 번들(있으면)
find "$BIN_DIR" -maxdepth 1 -name '*.bundle' -print0 | sort -z | while IFS= read -r -d '' b; do
  ditto --norsrc "$b" "$APP/Contents/Resources/$(basename "$b")"
done

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" scripts/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"

say "아이콘 생성"
ICONSET="$DIST/.AppIcon.iconset"
swift scripts/make-icon.swift "$ICONSET" >/dev/null
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$ICONSET"
rm -rf "$ICONSET"

say "파일 시각 정규화 ($STAMP UTC)"
find "$APP" -exec touch -h -t "$STAMP" {} +
xattr -cr "$APP"

say "서명 (${IDENTITY/#-/ad-hoc}, Hardened Runtime, 마이크 entitlement)"
# 안쪽부터: 포함된 프레임워크 → 앱
if [[ -d "$APP/Contents/Frameworks" ]]; then
  find "$APP/Contents/Frameworks" -maxdepth 1 -name '*.framework' -print0 | sort -z | while IFS= read -r -d '' fw; do
    codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$fw"
  done
fi
codesign --force --options runtime --timestamp=none \
  --identifier app.maru.Maru \
  --entitlements scripts/Maru.entitlements \
  --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

say "검증"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -p - | grep -q 'audio-input' \
  || { echo "오류: 마이크 entitlement 누락" >&2; exit 1; }
plutil -extract NSMicrophoneUsageDescription raw "$APP/Contents/Info.plist" >/dev/null \
  || { echo "오류: NSMicrophoneUsageDescription 누락" >&2; exit 1; }
codesign -dv "$APP" 2>&1 | grep -E '^(Identifier|Format|CodeDirectory|Signature|Runtime Version)' || true

HASH="$(shasum -a 256 "$APP/Contents/MacOS/Maru" | cut -d' ' -f1)"
echo "$HASH  Maru.app/Contents/MacOS/Maru" > "$DIST/Maru.sha256"
say "실행 파일 SHA-256: $HASH"

if [[ $VERIFY_REPRO == 1 ]]; then
  say "재현성 확인: 깨끗한 두 번째 빌드"
  rm -rf .build/arm64-apple-macosx/release
  BIN2="$(build)"
  TMP="$(mktemp -d)"
  cp "$BIN2" "$TMP/Maru" && strip -S "$TMP/Maru"
  codesign --force --options runtime --timestamp=none --identifier app.maru.Maru \
    --entitlements scripts/Maru.entitlements --sign - "$TMP/Maru" 2>/dev/null
  cp "$APP/Contents/MacOS/Maru" "$TMP/Maru.first"
  # 번들 서명은 Info.plist 를 봉인하므로 단독 실행 파일은 동일 조건으로 다시 서명해 비교
  codesign --force --options runtime --timestamp=none --identifier app.maru.Maru \
    --entitlements scripts/Maru.entitlements --sign - "$TMP/Maru.first" 2>/dev/null
  H1="$(shasum -a 256 "$TMP/Maru.first" | cut -d' ' -f1)"
  H2="$(shasum -a 256 "$TMP/Maru" | cut -d' ' -f1)"
  rm -rf "$TMP"
  if [[ "$H1" == "$H2" ]]; then say "재현성 OK ($H1)"; else echo "재현성 불일치: $H1 vs $H2" >&2; exit 2; fi
fi

say "완료: $APP"
