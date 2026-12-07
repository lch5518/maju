#!/usr/bin/env bash
# 자막 창 끌기 영역과 배경 투명도 검사 (격리 데모만. 실제 마루·실제 커서·다른 앱·시스템 설정은 건드리지 않음).
#
# - 마우스는 데모 pid 에만 보냅니다(scripts/ui-mouse.swift, CGEvent.postToPid). 데모를 앞으로 가져오지 않아
#   자막 창은 처음부터 끝까지 비활성 창이고, 누름은 AppKit 의 "비활성 창 첫 누름" 경로로 들어갑니다.
# - 창 끌기는 macOS 창 서버가 실제 마우스를 따라 옮기는 기본 창 이동(WindowDragGesture)이라, 실제 버튼이 눌려 있지 않은
#   합성 끌기로는 창이 움직이지 않습니다. 그래서 "끌기 시작"은 AppKit 이 창 서버에 이동을 요청한 기록
#   (데모 표준 오류 "Window move completed without beginning")으로 셉니다. 실제로 옮겨지는 거리는 이 검사로 보지 못합니다.
#   동작마다 누를 점을 직전에 다시 계산하고, 실제 창 위치 변화(Δ)를 바로 비교해 함께 적습니다(합성 입력에서는 Δ0,0 이 정상).
# - ui-mouse 는 실제 마우스 버튼이 모두 놓여 있고 실제 입력이 1.5초 쉴 때만 누릅니다. 사용자가 버튼을 누르고 있는 순간
#   끌기가 시작되면 창 서버가 데모 창을 사용자의 실제 마우스에 붙이기 때문입니다(실측). 쉬지 않으면 그 동작은 "건너뜀".
# - 투명도는 데모가 자막 창 뒤에 띄운 배경 창(흰 문서 칸) 위를 데모 창만 찍어(ScreenCaptureKit) 상대 휘도로 잽니다.
# 사용: scripts/overlay-drag-check.sh <출력 폴더>   MARU_DEMO_FROM=dist/Maru.app 이면 패키지한 릴리스 실행 파일로.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:?출력 폴더}
mkdir -p "$OUT" .build/ui-demo
LOG="$OUT/overlay-drag-check.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
PASS=0 FAIL=0
check() { if [[ "$2" == "$3" ]]; then PASS=$((PASS + 1)); say "PASS $1: $2"; else FAIL=$((FAIL + 1)); say "FAIL $1: $2 (기대 $3)"; fi; }
T=.build/ui-demo
for t in ui-windows ui-ax ui-keys ui-mouse ui-capture ui-luma; do swiftc -O -o "$T/$t" "scripts/$t.swift" 2>/dev/null; done
MARU_DEMO_PREPARE_ONLY=1 scripts/ui-demo.sh
APP=$T/MaruUIDemo.app/Contents/MacOS/Maru ERR="$OUT/demo-stderr.log"
say "실행 파일: ${MARU_DEMO_FROM:-디버그 빌드} · $(sw_vers -productVersion) · $(date '+%F %T')"

launch() {
  # PRE: 맨 앞에 둘 사용자 기본값 인자 쌍(-키 값). AppKit 은 '-' 로 시작하는 인자 다음 인자를 그 값으로 짝지어 읽어서,
  # 짝이 어긋난 낱개 값(예: Always)은 열 파일로 보고 창을 열지 않습니다(실측).
  # shellcheck disable=SC2086
  "$APP" ${PRE:-} --ui-demo --demo-appearance=light --demo-size=760x560 "$@" >/dev/null 2>"$ERR" &
  PID=$!; sleep 6
  WID=$($T/ui-windows "$PID" | grep ' 자막$' | cut -d' ' -f1 || true)
  [[ -n "$WID" ]] || { say "FAIL 자막 창이 열리지 않음: $*"; FAIL=$((FAIL + 1)); }
  read -r X Y W H <<<"$(geom)"
}
finish() { kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; }
trap finish EXIT
geom() { $T/ui-windows "$PID" | grep ' 자막$' | cut -d' ' -f2-5 || true; }
# 자막 창 안의 요소는 자막 창에서만, 설정 컨트롤은 창 제목과 상관없이 컨트롤 이름으로 찾습니다(AXW=).
ax() { MARU_AX_WINDOW=${AXW-자막} $T/ui-ax "$PID" "$@"; }
moves() { grep -c 'Window move' "$ERR" || true; }
wins() { $T/ui-windows "$PID" | wc -l | tr -d ' '; }
# 누를 점은 동작 직전에 다시 계산합니다: "win <x> <y>"(창 왼쪽 위에서, 음수는 오른쪽·아래 끝에서),
# "ax <이름> [x 오프셋]"(접근성 요소 가운데, 오프셋이 음수면 오른쪽 끝에서).
point() {
  local x y w h
  if [[ $1 == win ]]; then read -r x y w h <<<"$(geom)"
    echo "$(($2 < 0 ? x + w + $2 : x + $2)) $(($3 < 0 ? y + h + $3 : y + $3))"
  else read -r x y w h <<<"$(ax frame "$2")"
    local o=${3:-0}; echo "$((o == 0 ? x + w / 2 : (o > 0 ? x + o : x + w + o))) $((y + h / 2))"; fi
}
# 결과 "<창 이동 요청 수> Δ<실제 창 위치 변화>". 실제 입력이 쉬지 않아 건너뛰면 "건너뜀".
act() {
  local cmd=$1 p g0 e0 n0 rc=0; shift; p=$(point "$@"); g0=$(geom); e0=$(moves); n0=$(wins)
  # shellcheck disable=SC2086
  if [[ $cmd == drag ]]; then $T/ui-mouse "$PID" "$WID" drag $p 60 40 || rc=$?; else $T/ui-mouse "$PID" "$WID" "$cmd" $p || rc=$?; fi
  sleep 1
  [[ $rc == 3 ]] && { echo 건너뜀; return; }
  local a b c d; read -r a b _ <<<"$g0"; read -r c d _ <<<"$(geom)"
  echo "$(($(moves) - e0)) Δ$((c - a)),$((d - b))$([[ $cmd != drag ]] && echo " 새 창 $(($(wins) - n0))")"
}
# 팝오버는 비활성 앱에서 Esc 를 받지 않으므로 자막 창 여백을 눌러 닫습니다(움직이지 않는 누름은 끌기가 아님).
dismiss() { $T/ui-keys "$PID" escape; act click win 12 -12 >/dev/null; }

say "== 1. 비활성 자막 창: 끌리는 곳과 누름이 먼저인 곳 (교정이 지금 자막인 표본)"
say "   기대: 끌리는 곳은 창 이동 요청 1, 합성 입력이라 실제 위치 변화는 Δ0,0 (창 서버는 실제 마우스만 따라감)"
launch --demo-overlay --demo-correction-last
check "데모가 맨 앞이 아님(자막 창 비활성)" "$(ax frontmost)" false
check "끌기: 상태 문구" "$(act drag win 60 23)" "1 Δ0,0"
check "끌기: 조작 줄의 빈 곳" "$(act drag win $((W / 2)) 23)" "1 Δ0,0"
check "끌기: 이전 번역 줄" "$(act drag ax '이전 번역, 영어 → 한국어, 좋은 아침입니다. 오늘 와 주셔서 감사합니다.')" "1 Δ0,0"
check "끌기: 지금 번역 글자" "$(act drag ax 'I set up a new Kubernetes cluster yesterday.' 40)" "1 Δ0,0"
check "끌기: 원문 글자(교정 링크 밖)" "$(act drag ax '어제 Kubernetes 클러스터를 새로 올렸어요.' -30)" "1 Δ0,0"
check "끌기: 읽는 면의 빈 곳" "$(act drag win -40 $((H / 2)))" "1 Δ0,0"
check "창 밖(오른쪽 가장자리 +2pt)은 끌기 아님" "$(act drag win $((W + 2)) $((H / 2)))" "0 Δ0,0"
check "움직이지 않는 누름은 끌기 아님(번역 글자)" "$(act click ax 'I set up a new Kubernetes cluster yesterday.' 40)" "0 Δ0,0 새 창 0"
check "교정 단어 링크 → 교정 전/후 팝오버" "$(act click ax Kubernetes)" "0 Δ0,0 새 창 1"
dismiss; check "팝오버 닫힘" "$(wins)" 2
check "'교정 1건' 버튼 → 교정 전/후 팝오버" "$(act click ax '사전 교정 1건, 교정 전후 보기')" "0 Δ0,0 새 창 1"
dismiss
check "오른쪽 클릭 → 복사 메뉴" "$(act rclick ax 'I set up a new Kubernetes cluster yesterday.' 40)" "0 Δ0,0 새 창 1"
dismiss
check "⌃클릭 → 복사 메뉴" "$(act ctrlclick ax 'I set up a new Kubernetes cluster yesterday.' 40)" "0 Δ0,0 새 창 1"
dismiss
read -r _ _ _ th <<<"$(ax frame 'I set up a new Kubernetes cluster yesterday.')"
check "글자 크게 버튼(첫 누름)" "$(act click ax '자막 창 글자 크게 (⌥⌘+)')" "0 Δ0,0 새 창 0"
read -r _ _ _ th2 <<<"$(ax frame 'I set up a new Kubernetes cluster yesterday.')"
check "글자 크게가 적용됨(번역 글자 높이 $th → $th2)" "$([[ $th2 -gt $th ]] && echo 예 || echo 아니오)" 예
check "통역 시작 버튼(첫 누름)" "$(act click ax '통역 시작')" "0 Δ0,0 새 창 0"
check "통역이 시작됨" "$(ax frame '통역 정지' >/dev/null 2>&1 && echo 예 || echo 아니오)" 예
check "끝까지 데모는 맨 앞이 아님(포커스 그대로)" "$(ax frontmost)" false
finish

say "== 2. 넘치는 자막: 스크롤 휠, '최신 자막으로', 스크롤 막대 손잡이 (늘 보이는 스크롤 막대)"
# 이 프로세스에서만 스크롤 막대를 늘 보이게 합니다(인자 도메인, 저장하지 않음).
PRE="-AppleShowScrollBars Always" launch --demo-overlay --demo-correction-last --demo-overlay-size=460x180 --demo-overlay-scale=2.0
for _ in 1 2; do $T/ui-mouse "$PID" "$WID" scroll $(point win $((W / 2)) -40) 30; sleep 0.6; done
check "휠로 위로 → '최신 자막으로' 나타남" "$(ax frame '최신 자막으로' >/dev/null 2>&1 && echo 예 || echo 아니오)" 예
check "'최신 자막으로' 누름" "$(act click ax '최신 자막으로')" "0 Δ0,0 새 창 0"
check "맨 아래로 돌아가 버튼이 사라짐" "$(ax frame '최신 자막으로' >/dev/null 2>&1 && echo 남음 || echo 사라짐)" 사라짐
before=$(ax value role:AXScrollBar | cut -d' ' -f1)
e0=$(moves); $T/ui-mouse "$PID" "$WID" drag $(point ax role:AXValueIndicator) 0 -50; sleep 0.8
after=$(ax value role:AXScrollBar | cut -d' ' -f1)
check "손잡이 끌기 → 스크롤(값 $before → $after), 창 끌기 아님" "$(awk -v a="$after" -v b="$before" 'BEGIN{print (a<b) ? "스크롤" : "그대로"}')/$(($(moves) - e0))" 스크롤/0
finish

say "== 3. 배경 투명도: 설정 › 일반 › 자막 창 배경 투명도 (열려 있는 자막 창에 바로 적용)"
launch --demo-overlay --demo-backdrop --demo-settings --demo-correction-last
MAIN=$($T/ui-windows "$PID" | grep ' 마루 통역$' | cut -d' ' -f1)
check "슬라이더 접근성 이름·값·켜짐" "$(AXW= ax value '자막 창 배경 투명도')" "0.7 | 70% | 켜짐"
# shot: 찍기 직전 자막 창 위치를 다시 읽고 자막 창 영역만 찍습니다(데모 창만). BW: 배경 창의 흰 문서 칸이 자막 창 왼쪽에서 덮는 너비.
# plate: 흰 문서 칸 위, 글자 없는 아래 여백 띠의 가장 밝은 픽셀 = 흰 바탕이 유리 판을 지나 보이는 밝기.
# ink: 같은 사진에서 흰 문서 칸 위 지금 번역 글자의 가장 밝은 픽셀.
shot() { read -r X Y W H <<<"$(geom)"; BW=$(( (W + 112) / 3 - 56 ))
  $T/ui-capture "$PID" "$X" "$Y" "$W" "$H" "$OUT/overlay-$1.png" 2>/dev/null; }
plate() { $T/ui-luma "$OUT/overlay-$1.png" 12 $((H - 15)) $((BW - 40)) 6 "$W" | sed 's/max=\([0-9.]*\).*/\1/'; }
ink() { local tx ty tw th; read -r tx ty tw th <<<"$(ax frame 'I set up a new Kubernetes cluster yesterday.')"
  $T/ui-luma "$OUT/overlay-$1.png" $((tx - X)) $((ty - Y)) $((BW - tx + X)) "$th" "$W" | sed 's/max=\([0-9.]*\).*/\1/'; }
screencapture -x -o -l "$MAIN" "$OUT/main-before.png"
L=()
for v in 70 90 50 30; do
  [[ $v != 70 ]] && { AXW= ax set '자막 창 배경 투명도' "0.$v" >/dev/null; sleep 0.8; }
  shot "$v"; L[$v]=$(plate "$v")
  say "     $v%: 슬라이더 $(AXW= ax value '자막 창 배경 투명도' | cut -d'|' -f2 | tr -d ' ') · 흰 바탕 위 판 밝기 ${L[$v]} · 흰 글자 밝기 $(ink "$v")"
done
check "높을수록 맑음(30% < 50% < 70% < 90%)" "$(awk -v a="${L[30]}" -v b="${L[50]}" -v c="${L[70]}" -v d="${L[90]}" 'BEGIN{print (a<b && b<c && c<d) ? "예" : "아니오"}')" 예
check "글자는 흐려지지 않음(30%·90% 모두 흰 글자 1.000)" "$(ink 30) $(ink 90)" "1.000 1.000"
screencapture -x -o -l "$MAIN" "$OUT/main-after.png"
check "메인 창은 바뀌지 않음(다른 픽셀 수)" "$($T/ui-luma diff "$OUT/main-before.png" "$OUT/main-after.png")" 0
AXW= ax press '자막 창 배경 투명도 기본값' >/dev/null; sleep 0.6
check "'기본' 버튼 → 70%" "$(AXW= ax value '자막 창 배경 투명도')" "0.7 | 70% | 켜짐"
finish

say "== 4. 손쉬운 사용 (데모 프로세스의 SwiftUI 환경 값만, 시스템 설정은 바꾸지 않음)"
launch --demo-overlay --demo-backdrop --demo-settings --demo-correction-last --demo-increase-contrast
for v in 50 90; do AXW= ax set '자막 창 배경 투명도' "0.$v" >/dev/null; sleep 0.8; shot "ic-$v"; L[$v]=$(plate "ic-$v"); done
check "대비 높이기: 50%·90% 모두 최소 62% 흐림 층(판 밝기 같음)" "${L[50]}" "${L[90]}"
check "대비 높이기 안내" "$(AXW= ax dump 14 | grep -c '대비 높이기가 켜져 있어')" 1
finish
for v in 30 90; do
  launch --demo-overlay --demo-backdrop --demo-settings --demo-correction-last --demo-reduce-transparency --demo-overlay-transparency="0.$v"
  shot "rt-$v"; L[$v]=$(plate "rt-$v")
  check "투명도 줄이기($v%로 저장된 값): 슬라이더 꺼짐" "$(AXW= ax value '자막 창 배경 투명도' | cut -d'|' -f3 | tr -d ' ')" 꺼짐
  finish
done
check "투명도 줄이기: 30%·90% 모두 불투명 바탕(판 밝기 같음)" "${L[30]}" "${L[90]}"

defaults delete app.maru.Maru.uidemo >/dev/null 2>&1 || true
say "결과: PASS $PASS · FAIL $FAIL"
[[ $FAIL == 0 ]]
