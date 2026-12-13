#!/usr/bin/env bash
# Maju.app 패키징 — 재현 가능한 릴리스 빌드 + 번들 조립 + Hardened Runtime 서명.
#
# 사용:
#   scripts/package.sh                 # dist/Maju.app (ad-hoc 서명)
#   MAJU_SIGN_IDENTITY="Developer ID Application: …" scripts/package.sh
#
# 재현성
#   - 버전/빌드 번호와 모든 파일 시각은 마지막 커밋(SOURCE_DATE_EPOCH)에서 유도
#   - 절대 경로 제거(-file-prefix-map), 디버그 심볼 제거(strip -S) 후 서명
#   - ad-hoc 서명은 타임스탬프가 없어 같은 입력이면 같은 서명이 나옵니다
#   - 같은 툴체인·SDK 에서 두 번 빌드해 실행 파일 SHA-256 이 같은지 `--verify-repro` 로 확인할 수 있습니다
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DIST="${MAJU_DIST:-$ROOT/dist}"
APP="$DIST/Maju.app"
IDENTITY="${MAJU_SIGN_IDENTITY:--}"
# ad-hoc 서명은 Team ID 가 없어 Hardened Runtime 라이브러리 검증이 포함 프레임워크를 거부하므로
# ad-hoc 일 때만 disable-library-validation 이 추가된 entitlements 와 --timestamp=none 을 사용합니다.
# Developer ID 서명은 공증(notarization)에 보안 타임스탬프(--timestamp)가 필요합니다.
if [[ "$IDENTITY" == "-" ]]; then
  ENTITLEMENTS=scripts/Maju.adhoc.entitlements
  TIMESTAMP_FLAG="--timestamp=none"
else
  ENTITLEMENTS=scripts/Maju.entitlements
  TIMESTAMP_FLAG="--timestamp"
fi
VERIFY_REPRO=0
[[ "${1:-}" == "--verify-repro" ]] && VERIFY_REPRO=1

export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct 2>/dev/null || echo 1767225600)}"
export ZERO_AR_DATE=1
VERSION="${MAJU_VERSION:-$(cat VERSION 2>/dev/null || echo 0.1.0)}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
STAMP="$(date -u -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S)"

say() { printf '\033[1m▸ %s\033[0m\n' "$*"; }

for p in Packages/LocalKit/Package.swift Packages/GeminiBridge/Package.swift; do
  [[ -f "$p" ]] || { echo "오류: $p 가 없습니다. LocalKit/GeminiBridge 브랜치를 먼저 병합하세요." >&2; exit 1; }
done

# 실행 파일에 실제 SDK 버전을 적습니다 (minos 26.0 유지, sdk = xcrun 이 고른 SDK). scripts/sdk-link-flags.sh 참고.
read -r -a LINK_FLAGS <<<"$(scripts/sdk-link-flags.sh | tr '\n' ' ')"

build() {
  swift build -c release --arch arm64 --product Maju "${LINK_FLAGS[@]}" \
    -Xswiftc -file-prefix-map -Xswiftc "$ROOT=." \
    -Xcc -ffile-prefix-map="$ROOT=." >&2
  echo "$(swift build -c release --arch arm64 --show-bin-path)/Maju"
}

say "툴체인: $(swift --version 2>&1 | head -1)"
say "릴리스 빌드 (arm64, SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH)"
BIN="$(build)"
BIN_DIR="$(dirname "$BIN")"

# 실행 파일 후처리 (번들과 재현성 검사에서 동일하게 사용): 디버그 심볼 제거 + 프레임워크 rpath.
prepare_binary() {
  install -m 0755 "$1" "$2"
  strip -S "$2"
  if [[ "${3:-0}" == 1 ]] && ! otool -l "$2" | grep -q '@executable_path/../Frameworks'; then
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$2"
  fi
}

say "번들 조립: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# 동적 프레임워크 포함 (예: LocalKit 의 whisper.framework 바이너리 타깃)
FRAMEWORKS=()
while IFS= read -r -d '' fw; do FRAMEWORKS+=("$fw"); done \
  < <(find "$BIN_DIR" -maxdepth 1 -name '*.framework' -print0 | sort -z)
HAS_FW=0
if (( ${#FRAMEWORKS[@]} )); then
  HAS_FW=1
  mkdir -p "$APP/Contents/Frameworks"
  for fw in "${FRAMEWORKS[@]}"; do
    ditto --norsrc "$fw" "$APP/Contents/Frameworks/$(basename "$fw")"
  done
fi
prepare_binary "$BIN" "$APP/Contents/MacOS/Maju" "$HAS_FW"
# SwiftPM 리소스 번들(있으면)
find "$BIN_DIR" -maxdepth 1 -name '*.bundle' -print0 | sort -z | while IFS= read -r -d '' b; do
  ditto --norsrc "$b" "$APP/Contents/Resources/$(basename "$b")"
done

# 앱 라이선스·제3자 고지와 라이선스 원문 (Maju Apache-2.0, FluidAudio Apache-2.0, fastcluster BSD-2, whisper.cpp MIT, Phosphor MIT)
install -m 0644 LICENSE "$APP/Contents/Resources/LICENSE"
install -m 0644 THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/THIRD-PARTY-NOTICES.md"
mkdir -p "$APP/Contents/Resources/licenses"
for f in licenses/*.txt; do install -m 0644 "$f" "$APP/Contents/Resources/licenses/$(basename "$f")"; done

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" scripts/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
for strings in Resources/*.lproj/InfoPlist.strings; do
  plutil -lint "$strings" >/dev/null
  language_dir="$(basename "$(dirname "$strings")")"
  mkdir -p "$APP/Contents/Resources/$language_dir"
  install -m 0644 "$strings" "$APP/Contents/Resources/$language_dir/InfoPlist.strings"
done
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
    codesign --force --options runtime "$TIMESTAMP_FLAG" --sign "$IDENTITY" "$fw"
  done
fi
codesign --force --options runtime "$TIMESTAMP_FLAG" \
  --identifier app.maju.Maju \
  --entitlements "$ENTITLEMENTS" \
  --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

say "검증"
xcrun vtool -show-build "$APP/Contents/MacOS/Maju" | awk '/minos|sdk/ {printf "    %s %s\n", $1, $2}'
SDK_STAMP="$(xcrun vtool -show-build "$APP/Contents/MacOS/Maju" | awk '$1=="sdk" {print $2}')"
[[ "$SDK_STAMP" == "$(xcrun --sdk macosx --show-sdk-version)" ]] \
  || { echo "오류: 실행 파일 SDK($SDK_STAMP)가 사용한 SDK와 다릅니다" >&2; exit 1; }
codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -p - | grep -q 'audio-input' \
  || { echo "오류: 마이크 entitlement 누락" >&2; exit 1; }
plutil -extract NSMicrophoneUsageDescription raw "$APP/Contents/Info.plist" >/dev/null \
  || { echo "오류: NSMicrophoneUsageDescription 누락" >&2; exit 1; }
codesign -dv "$APP" 2>&1 | grep -E '^(Identifier|Format|CodeDirectory|Signature|Runtime Version)' || true

say "번들 실행 점검: 깨끗한 환경에서 --self-check (dyld·서명·프레임워크 로드 회귀 감지)"
if ! env -i HOME="$HOME" PATH=/usr/bin:/bin "$APP/Contents/MacOS/Maju" --self-check > "$DIST/.selfcheck.out" 2>&1; then
  echo "오류: 번들 실행 실패 — $DIST/.selfcheck.out" >&2
  sed -n 1,20p "$DIST/.selfcheck.out" >&2
  exit 3
fi
grep -E '^(번들|로컬 모델|Cohere 런타임|언어 팩 \[고품질\]|전역 단축키)' "$DIST/.selfcheck.out" | sed 's/^/    /'
rm -f "$DIST/.selfcheck.out"

HASH="$(shasum -a 256 "$APP/Contents/MacOS/Maju" | cut -d' ' -f1)"
echo "$HASH  Maju.app/Contents/MacOS/Maju" > "$DIST/Maju.sha256"
say "실행 파일 SHA-256: $HASH"

if [[ $VERIFY_REPRO == 1 ]]; then
  say "재현성 확인: 빌드 산출물을 지우고 처음부터 다시 빌드"
  TMP="$(mktemp -d)"
  # 첫 번째 결과: 번들의 서명된 실행 파일과 같은 처리를 한 단독 사본
  prepare_binary "$BIN" "$TMP/Maju.1" "$HAS_FW"
  rm -rf "$BIN_DIR" "$ROOT/.build/out/Intermediates.noindex"
  BIN2="$(build)"
  prepare_binary "$BIN2" "$TMP/Maju.2" "$HAS_FW"
  for f in "$TMP/Maju.1" "$TMP/Maju.2"; do
    codesign --force --options runtime --timestamp=none --identifier app.maju.Maju \
      --entitlements "$ENTITLEMENTS" --sign - "$f" 2>/dev/null
  done
  H1="$(shasum -a 256 "$TMP/Maju.1" | cut -d' ' -f1)"
  H2="$(shasum -a 256 "$TMP/Maju.2" | cut -d' ' -f1)"
  rm -rf "$TMP"
  if [[ "$H1" == "$H2" ]]; then say "재현성 OK ($H1)"; else echo "재현성 불일치: $H1 vs $H2" >&2; exit 2; fi
fi

say "완료: $APP"
