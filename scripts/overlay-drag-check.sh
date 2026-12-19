#!/usr/bin/env bash
# 자막 창 끌기 영역·배경 투명도·위치와 크기 기억·머리 줄 배치 검사 (격리 데모만. 실제 마주·실제 커서·다른 앱·시스템 설정은 건드리지 않음).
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
# - 위치·크기 기억(5)은 별도 프로세스 셋이 검사 도메인 app.maju.Maju.uidemo.frame 하나를 나눠 씁니다(--demo-remember-frame,
#   시작·끝에 지움). 옮기기는 접근성 위치 설정, 크기는 데모 프로세스 안의 실제 창 setFrame(--demo-overlay-resize)입니다:
#   이 창은 접근성 크기 설정을 받지 않고, pid 로 보낸 가장자리 끌기는 창 이동이 됩니다(실측). 그래서 실제 마우스의
#   가장자리 크기 조절(라이브 리사이즈)과 여러 화면(음수 좌표·화면 분리)은 이 검사로 보지 못하고 단위 테스트로만 봅니다.
# 사용: scripts/overlay-drag-check.sh <출력 폴더>   MAJU_DEMO_FROM=dist/Maju.app 이면 패키지한 릴리스 실행 파일로.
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
MAJU_DEMO_PREPARE_ONLY=1 scripts/ui-demo.sh
APP=$T/MajuUIDemo.app/Contents/MacOS/Maju ERR="$OUT/demo-stderr.log"
say "실행 파일: ${MAJU_DEMO_FROM:-디버그 빌드} · $(sw_vers -productVersion) · $(date '+%F %T')"

launch() {
  # PRE: 맨 앞에 둘 사용자 기본값 인자 쌍(-키 값). AppKit 은 '-' 로 시작하는 인자 다음 인자를 그 값으로 짝지어 읽어서,
  # 짝이 어긋난 낱개 값(예: Always)은 열 파일로 보고 창을 열지 않습니다(실측).
  # shellcheck disable=SC2086
  "$APP" ${PRE:-} --ui-demo --demo-lang=ko --demo-appearance=light --demo-size=760x560 "$@" >/dev/null 2>"$ERR" &
  PID=$!; sleep 6
  WID=$($T/ui-windows "$PID" | grep ' 자막$' | cut -d' ' -f1 || true)
  [[ -n "$WID" ]] || { say "FAIL 자막 창이 열리지 않음: $*"; FAIL=$((FAIL + 1)); }
  read -r X Y W H <<<"$(geom)"
}
finish() { kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; }
trap finish EXIT
geom() { $T/ui-windows "$PID" | grep ' 자막$' | cut -d' ' -f2-5 || true; }
# 자막 창 안의 요소는 자막 창에서만, 설정 컨트롤은 창 제목과 상관없이 컨트롤 이름으로 찾습니다(AXW=).
ax() { MAJU_AX_WINDOW=${AXW-자막} $T/ui-ax "$PID" "$@"; }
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
check "끌기: 머리 줄 왼쪽 끝(이전 번역의 말한 쪽)" "$(act drag win 30 23)" "1 Δ0,0"
check "끌기: 머리 줄의 빈 곳(이전 번역 뒤, 조작 앞)" "$(act drag win -260 23)" "1 Δ0,0"
check "끌기: 이전 번역 줄" "$(act drag ax '이전 번역, 영어 → 한국어, 좋은 아침입니다. 오늘 와 주셔서 감사합니다.')" "1 Δ0,0"
check "끌기: 지금 번역 글자" "$(act drag ax 'I set up a new Kubernetes cluster yesterday.' 40)" "1 Δ0,0"
check "끌기: 원문 글자(교정 링크 밖)" "$(act drag ax '어제 Kubernetes 클러스터를 새로 올렸어요.' -30)" "1 Δ0,0"
check "끌기: 읽는 면의 빈 곳" "$(act drag win -40 $((H / 2)))" "1 Δ0,0"
check "창 밖(오른쪽 가장자리 +2pt)은 끌기 아님" "$(act drag win $((W + 2)) $((H / 2)))" "0 Δ0,0"
check "움직이지 않는 누름은 끌기 아님(번역 글자)" "$(act click ax 'I set up a new Kubernetes cluster yesterday.' 40)" "0 Δ0,0 새 창 0"
check "교정 단어 링크 → 교정 전/후 팝오버" "$(act click ax Kubernetes)" "0 Δ0,0 새 창 1"
dismiss; check "팝오버 닫힘" "$(wins)" 2
check "'교정 1건' 버튼 → 교정 전/후 팝오버" "$(act click ax '사전 교정 1건, 교정 전후 보기')" "0 Δ0,0 새 창 1"
dismiss; check "팝오버 닫힘" "$(wins)" 2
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
MAIN=$($T/ui-windows "$PID" | grep ' Maju$' | cut -d' ' -f1)
check "슬라이더 접근성 이름·값·켜짐(기본 80%)" "$(AXW= ax value '자막 창 배경 투명도')" "0.8 | 80% | 켜짐"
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
for v in 80 95 50 30; do
  [[ $v != 80 ]] && { AXW= ax set '자막 창 배경 투명도' "0.$v" >/dev/null; sleep 0.8; }
  shot "$v"; L[$v]=$(plate "$v")
  say "     $v%: 슬라이더 $(AXW= ax value '자막 창 배경 투명도' | cut -d'|' -f2 | tr -d ' ') · 흰 바탕 위 판 밝기 ${L[$v]} · 흰 글자 밝기 $(ink "$v")"
done
check "높을수록 맑음(30% < 50% < 80% < 95%)" "$(awk -v a="${L[30]}" -v b="${L[50]}" -v c="${L[80]}" -v d="${L[95]}" 'BEGIN{print (a<b && b<c && c<d) ? "예" : "아니오"}')" 예
check "글자는 흐려지지 않음(30%·95% 모두 흰 글자 1.000)" "$(ink 30) $(ink 95)" "1.000 1.000"
screencapture -x -o -l "$MAIN" "$OUT/main-after.png"
check "메인 창은 바뀌지 않음(다른 픽셀 수)" "$($T/ui-luma diff "$OUT/main-before.png" "$OUT/main-after.png")" 0
AXW= ax press '자막 창 배경 투명도 기본값' >/dev/null; sleep 0.6
check "'기본' 버튼 → 80%" "$(AXW= ax value '자막 창 배경 투명도')" "0.8 | 80% | 켜짐"
finish

say "== 4. 손쉬운 사용 (데모 프로세스의 SwiftUI 환경 값만, 시스템 설정은 바꾸지 않음)"
launch --demo-overlay --demo-backdrop --demo-settings --demo-correction-last --demo-increase-contrast
for v in 50 95; do AXW= ax set '자막 창 배경 투명도' "0.$v" >/dev/null; sleep 0.8; shot "ic-$v"; L[$v]=$(plate "ic-$v"); done
check "대비 높이기: 50%·95% 모두 최소 62% 흐림 층(판 밝기 같음)" "${L[50]}" "${L[95]}"
check "대비 높이기 안내" "$(AXW= ax dump 14 | grep -c '대비 높이기가 켜져 있어')" 1
finish
for v in 30 95; do
  launch --demo-overlay --demo-backdrop --demo-settings --demo-correction-last --demo-reduce-transparency --demo-overlay-transparency="0.$v"
  shot "rt-$v"; L[$v]=$(plate "rt-$v")
  check "투명도 줄이기($v%로 저장된 값): 슬라이더 꺼짐" "$(AXW= ax value '자막 창 배경 투명도' | cut -d'|' -f3 | tr -d ' ')" 꺼짐
  finish
done
check "투명도 줄이기: 30%·95% 모두 불투명 바탕(판 밝기 같음)" "${L[30]}" "${L[95]}"

say "== 5. 위치·크기 기억: 보통 여는 경로(툴바·⇧⌘K·⌘↩ 시작)로 열고, 닫았다 열기·⌘Q 뒤 다시 실행 (별도 프로세스 셋)"
FD=app.maju.Maju.uidemo.frame
defaults delete "$FD" >/dev/null 2>&1 || true
# 주 화면: 전체 높이 SH, 보이는 영역 VX VY VW VH (왼쪽 위 기준 pt)
read -r _ _ _ SH VX VY VW VH <<<"$($T/ui-windows screens | head -1)"
# 자막 창을 열지 않고 시작합니다(--demo-overlay 없음). 위치·크기만 검사 도메인에 저장·복원.
launch_closed() { "$APP" --ui-demo --demo-lang=ko --demo-appearance=light --demo-size=760x560 --demo-remember-frame "$@" >/dev/null 2>"$ERR" &
  PID=$!; sleep 6; }
quit() { $T/ui-keys "$PID" cmd+q >/dev/null; for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
  kill -0 "$PID" 2>/dev/null && echo 남음 || echo 종료; }
saved() { defaults read "$FD" overlayFrame 2>/dev/null || echo 없음; }
launch_closed --demo-correction-last
check "시작할 때 자막 창을 열지 않음" "$(geom)" ""
AXW= ax press '항상 위 자막 창' >/dev/null; sleep 1.5
read -r X Y W H <<<"$(geom)"
check "처음 열기(툴바, 저장값 없음): 작은 기본 크기" "${W}×${H}" "820×160"
check "처음 열기: 보이는 영역 아래 가운데(아래에서 40pt)" "$X $((Y + H))" "$((VX + (VW - 820) / 2)) $((VY + VH - 40))"
ax move 자막 100 150 >/dev/null; sleep 0.6
check "접근성으로 옮김 → 저장(AppKit 좌표, 테두리만)" "$(saved)" "100.0 $((SH - 150 - 160)).0 820.0 160.0"
$T/ui-keys "$PID" cmd+shift+k; sleep 1; check "⇧⌘K 닫기" "$(geom)" ""
$T/ui-keys "$PID" cmd+shift+k; sleep 1.5; check "⇧⌘K 다시 열기 → 옮긴 자리" "$(geom)" "100 150 820 160"
check "⌘Q 종료" "$(quit)" 종료
launch_closed --demo-correction-last --demo-overlay-resize=700x320
check "다시 실행: 자막 창을 열지 않음" "$(geom)" ""
$T/ui-keys "$PID" cmd+shift+k; sleep 2
# 크기 바꾸기는 왼쪽 위를 고정하므로, 왼쪽 위가 (100,150)이면 다시 실행 뒤 저장한 자리로 열린 것입니다.
check "다시 실행 뒤 ⇧⌘K → 저장한 자리, 크기 바꿈(프로세스 안 실제 창) → 저장" "$(geom) / $(saved)" "100 150 700 320 / 100.0 $((SH - 150 - 320)).0 700.0 320.0"
$T/ui-keys "$PID" cmd+shift+k; sleep 1; $T/ui-keys "$PID" cmd+shift+k; sleep 1.5
check "닫았다 열기 → 바꾼 크기 그대로" "$(geom)" "100 150 700 320"
check "⌘Q 종료" "$(quit)" 종료
launch_closed --demo-correction-last
check "또 다시 실행: 자막 창을 열지 않음" "$(geom)" ""
M0=$($T/ui-windows "$PID" | grep ' Maju$' | cut -d' ' -f2-5)
$T/ui-keys "$PID" cmd+return; sleep 2
check "⌘↩ 통역 시작(단축키 경로)으로 열림 → 저장한 자리·크기" "$(geom)" "100 150 700 320"
check "데모는 맨 앞이 아님(다른 앱 포커스 그대로)" "$(ax frontmost)" false
sleep 8
check "합성 자막이 8초 동안 바뀌어도 창이 되돌아가지 않음" "$(geom)" "100 150 700 320"
check "메인 창 위치·크기는 그대로" "$($T/ui-windows "$PID" | grep ' Maju$' | cut -d' ' -f2-5)" "$M0"
check "⌘Q 종료" "$(quit)" 종료
# 저장값이 화면 밖·깨진 값이면 (주 화면 하나에서 볼 수 있는 경우만. 여러 화면·음수 좌표는 단위 테스트)
fit() { defaults write "$FD" overlayFrame -string "$1"; launch_closed --demo-empty; $T/ui-keys "$PID" cmd+shift+k; sleep 1.5; geom; finish; }
check "오른쪽 화면 밖에 걸친 저장값 → 보이는 영역 안으로" "$(fit "$((VW - 300)) 200 700 300")" "$((VX + VW - 700)) $((SH - 500)) 700 300"
check "어느 화면에도 없는 저장값 → 크기만 살려 아래 가운데" "$(fit "-50000 -40000 700 300")" "$((VX + (VW - 700) / 2)) $((VY + VH - 40 - 300)) 700 300"
check "화면보다 큰 저장값 → 보이는 영역 크기" "$(fit "-10 -10 9000 9000")" "$VX $VY $VW $VH"
check "깨진 저장값(nan) → 처음 배치" "$(fit "nan 1 2 3")" "$((VX + (VW - 820) / 2)) $((VY + VH - 40 - 160)) 820 160"
defaults delete "$FD" >/dev/null 2>&1 || true

say "== 6. 머리 줄: 이전 번역 한 줄 + 같은 줄 오른쪽 조작, 상태 문구 없음, 지금 번역이 바로 아래 (작은 기본 크기·키운 창)"
PREV='이전 번역, 영어 → 한국어, 좋은 아침입니다. 오늘 와 주셔서 감사합니다.'
CUR='I set up a new Kubernetes cluster yesterday.'
# "위 간격": 이전 번역 줄 아래 끝 → 지금 번역 글자 위 끝. "줄 맞춤": 이전 번역 줄과 글자 크기 버튼의 세로 가운데 차이.
layout() { local px py pw ph cx cy cw ch bx by bw bh
  read -r px py pw ph <<<"$(ax frame "$PREV")"; read -r cx cy cw ch <<<"$(ax frame "$CUR")"
  read -r bx by bw bh <<<"$(ax frame '자막 창 글자 작게 (⌥⌘−)')"
  echo "위 간격 $((cy - py - ph)) · 줄 맞춤 $(( (by + bh / 2) - (py + ph / 2) )) · 조작이 오른쪽 $([[ $bx -ge $((px + pw)) ]] && echo 예 || echo 아니오)"; }
status_texts() { ax dump 20 | grep -E '^ *AXStaticText' | grep -cE '대기|통역 중|자동 감지|로컬|Gemini' || true; }
G=()
for size in 기본 820x480; do
  # shellcheck disable=SC2046
  launch --demo-overlay --demo-correction-last $([[ $size != 기본 ]] && echo "--demo-overlay-size=$size")
  G[$H]=$(layout); say "     ${W}×${H}: ${G[$H]}"
  check "${W}×${H}: 상태·방향·범위 글자 없음" "$(status_texts)" 0
  finish
done
check "위 간격·줄 맞춤이 창 높이와 상관없이 같음(160 = 480)" "${G[160]}" "${G[480]}"
check "위 간격 16pt 이하, 줄 맞춤 ±2pt, 조작이 같은 줄 오른쪽" \
  "$(awk -v g="${G[160]}" 'BEGIN{split(g,a," "); print (a[3] >= 0 && a[3] <= 16 && a[7] >= -2 && a[7] <= 2 && a[11] == "예") ? "예" : g}')" 예
launch --demo-overlay --demo-correction-last
check "VoiceOver 는 상태 문장을 시작/정지 버튼 값으로 읽음" "$(ax dump 20 | grep -c 'AXButton "통역 시작" = 대기, 방향 자동 감지, 네트워크 범위')" 1
finish
# 빠른 차례 표본: 바로 앞 영어 차례가 아직 번역 중이라 이전 번역 줄이 비고, 그 차례(크게)와 지금 차례("번역 중…")가 읽는 면에.
for size in 기본 820x480; do
  # shellcheck disable=SC2046
  launch --demo-overlay --demo-rapid-turns $([[ $size != 기본 ]] && echo "--demo-overlay-size=$size")
  read -r _ by _ bh <<<"$(ax frame '자막 창 글자 작게 (⌥⌘−)')"
  read -r _ fy _ fh <<<"$(ax frame '마이그레이션은 얼마나 걸렸나요?')"
  read -r _ ty _ th <<<"$(ax frame '번역 중…')"
  say "     이전 번역 없음 ${W}×${H}: 창 위 $Y · 조작 ${by}+${bh} · 앞 차례 ${fy}+${fh} · 지금 번역 ${ty}+${th}"
  check "이전 번역 없음 ${W}×${H}: 이전 번역 줄·상태 글자 없음, 조작은 맨 위 줄" \
    "$(ax frame "$PREV" >/dev/null 2>&1 && echo 있음 || echo 없음) $(status_texts) $((by - Y <= 12 ? 1 : 0))" "없음 0 1"
  check "이전 번역 없음 ${W}×${H}: 지금 번역이 창 안에 보임" "$(( ty >= Y && ty + th <= Y + H ? 1 : 0 ))" 1
  [[ $H -ge 300 ]] && check "이전 번역 없음 ${W}×${H}: 앞 차례가 머리 줄 바로 아래(16pt 이하)" "$(( fy - by - bh <= 16 ? 1 : 0 ))" 1
  finish
done
launch --demo-overlay --demo-correction-last --demo-overlay-size=820x480 --demo-overlay-scale=2.0
read -r px py pw ph <<<"$(ax frame "$PREV")"; read -r cx cy cw ch <<<"$(ax frame "$CUR")"
say "     긴 지금 번역(글자 2배, 820×480): 이전 번역 ${py}+${ph} · 지금 번역 ${cy}+${ch}"
check "긴 번역(글자 2배)은 줄바꿈되고 머리 줄 바로 아래에서 시작" "$(( ch > 100 ? 1 : 0 )) $(( cy - py - ph <= 24 ? 1 : 0 ))" "1 1"
check "교정 링크·'교정 1건' 버튼이 그대로 있음" "$(ax frame Kubernetes >/dev/null && ax frame '사전 교정 1건, 교정 전후 보기' >/dev/null && echo 예)" 예
finish

defaults delete app.maju.Maju.uidemo >/dev/null 2>&1 || true
say "결과: PASS $PASS · FAIL $FAIL"
[[ $FAIL == 0 ]]
