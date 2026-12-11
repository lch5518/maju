#!/usr/bin/env bash
# 격리 데모(scripts/ui-demo.sh)에 키 입력과 접근성 동작을 보내 실제 상호작용을 검수합니다.
# 데모 프로세스에만 보내고(다른 앱에는 보내지 않음), 장면마다 데모를 끝냅니다. 시스템 설정은 바꾸지 않습니다.
# 결과: <출력 폴더>/interact-*.png, ax-*.txt, interact.log
# 사용: scripts/ui-interact.sh <출력 폴더>
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:?출력 폴더}
mkdir -p "$OUT" .build/ui-demo
for t in ui-windows ui-keys ui-ax; do swiftc -O -o ".build/ui-demo/$t" "scripts/$t.swift" 2>/dev/null; done
MAJU_DEMO_PREPARE_ONLY=1 scripts/ui-demo.sh
LOG="$OUT/interact.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }

launch() {
  MAJU_DEMO_REUSE=1 scripts/ui-demo.sh --demo-activate "$@" >/dev/null 2>&1 &
  sleep 3
  PID=$(pgrep -n -f "MajuUIDemo.app/Contents/MacOS/Maju")
  read -r WID X Y W H _ <<<"$(.build/ui-demo/ui-windows "$PID" | awk '$6=="마주"' | head -1)"
}
shot() { screencapture -x -o -l "$WID" "$OUT/$1.png"; say "  → $1.png"; }
region() { screencapture -x -R "$X,$Y,$W,$H" "$OUT/$1.png"; say "  → $1.png (창 영역)"; }
finish() { kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; }
radio() { .build/ui-demo/ui-ax "$PID" dump 12 | grep -E 'AXRadioButton|AXButton "통역|AXCheckBox' | sed 's/^ *//' | tr '\n' ' '; echo; }

say "1) 키보드: ⌘3 → ⌘↩ → ⌘1 → ⇧⌘K → ⌘↩ (밝은 모양 980×720, 빈 화면)"
launch --demo-appearance=light --demo-size=980x720 --demo-empty
say "  시작: $(radio)"
.build/ui-demo/ui-keys "$PID" cmd+3 cmd+return; sleep 6
say "  ⌘3 ⌘↩ 뒤: $(radio)"
shot interact-keyboard-running
.build/ui-demo/ui-keys "$PID" cmd+1 cmd+shift+k; sleep 2
say "  ⌘1 ⇧⌘K 뒤: $(radio)"
say "  창: $(.build/ui-demo/ui-windows "$PID" | awk '{print $6}' | tr '\n' ' ')"
.build/ui-demo/ui-keys "$PID" cmd+return; sleep 2
say "  ⌘↩ 뒤: $(radio)"
.build/ui-demo/ui-ax "$PID" dump 12 > "$OUT/ax-main.txt"; say "  → ax-main.txt (접근성 트리)"
finish

say "2) 통역 옵션 메뉴 (접근성 누르기)"
launch --demo-appearance=light --demo-size=980x720 --demo-scope=2
.build/ui-demo/ui-ax "$PID" front >/dev/null; sleep 0.6
(.build/ui-demo/ui-ax "$PID" press "통역 옵션" >>"$LOG" &); sleep 1.5
MENU=$(swift -e 'import CoreGraphics; let p = Int32(CommandLine.arguments[1])!; for w in (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []) where (w[kCGWindowOwnerPID as String] as? Int32) == p && (w[kCGWindowLayer as String] as? Int) == 101 { print(w[kCGWindowNumber as String]!) }' "$PID" 2>/dev/null | head -1)
if [[ -n "$MENU" ]]; then screencapture -x -o -l "$MENU" "$OUT/interact-options-menu.png"; say "  → interact-options-menu.png (메뉴 창만)"; else say "  메뉴 창을 찾지 못함"; fi
.build/ui-demo/ui-keys "$PID" escape
say "3) 네 범위 비교 팝오버"
.build/ui-demo/ui-ax "$PID" press "네 가지 네트워크 범위 비교" >>"$LOG"; sleep 1
region interact-scope-popover
.build/ui-demo/ui-keys "$PID" escape; sleep 0.5
say "4) 교정 전/후 팝오버 (키보드로도 닿는 '교정 N건' 버튼)"
.build/ui-demo/ui-ax "$PID" press "사전 교정 1건, 교정 전후 보기" >>"$LOG"; sleep 1
region interact-correction-popover
finish
defaults delete app.maju.Maju.uidemo >/dev/null 2>&1 || true
say "완료: $OUT"
