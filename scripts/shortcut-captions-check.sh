#!/usr/bin/env bash
# "단축키로 통역을 시작할 때 자막 창 열기" OS 수준 검사 (격리 데모 + 검사 전용 키 ⌃⇧F18, 실제 Carbon 단축키).
#
# - 격리 데모(scripts/ui-demo.sh --demo-hotkey-test, 합성 엔진·합성 입력)만 띄웁니다. 실제 기본 ⌃⇧↩ 는 보내지 않고,
#   실행 중인 실제 마주(app.maju.Maju)에는 키 입력·종료 요청·접근성 동작을 하지 않습니다.
# - 포커스를 빼앗지 않습니다: 지금 맨 앞 앱(사용자의 앱)을 그대로 둔 채 ⌃⇧F18 을 System Events 로 보냅니다.
#   보내기 직전마다 데모 기록에 '등록: ⌃⇧F18' 이 있고 다른 프로세스가 같은 조합을 독점 등록할 수 없는지(데모가 쥐고 있음)
#   확인합니다. 그래서 키는 데모 단축키로만 가고 맨 앞 앱에는 닿지 않습니다. 사용자가 타이핑 중이면 잠깐(최대 10초) 쉬기를
#   기다리고, 그래도 쉬지 않으면 그 단계를 건너뜁니다(SKIP). 마주 안 ⌘↩·⇧⌘K 는 데모 pid 에만 보냅니다(ui-keys).
# - 실제 마주(app.maju.Maju)가 실행 중이면 전역 키는 하나도 보내지 않습니다. 그때 단축키 단계는 같은 시작 경로
#   (AppModel.startRevealingCaptions → 자막 창 보이기)를 쓰는 ⌘↩ 를 데모 pid 에만 보내 대신 확인하고, 기록에 그렇게 남깁니다.
# - 다른 격리 데모나 hotkey-check.sh 가 실행 중이면(검사 키·검사 저장소를 같이 씀) 시작하지 않습니다.
#
# 순서: ① 처음 실행·창을 모두 닫음 → ⌃⇧F18 → 자막 창만 열림(메인 창 닫힌 채, 마주 비활성, 맨 앞 그대로)
#       ② 정지 → 자막 창과 마지막 자막이 남음  ③ 옮겨 둔 자막 창이 떠 있을 때 시작 → 그대로(위치·창 개수)
#       ④ 통역 중 자막 창을 닫으면 다시 열지 않음  ⑤ 설정 스위치 끄기(저장) → 단축키·⌘↩ 시작에도 열지 않음, 다시 실행해도 꺼짐
#       ⑥ 다시 켜기 → ⌘↩(데모 pid 에만) 시작 → 열림, 정지 → 남음  ⑦ ⌘H 로 가린 마주 → 자막 창만 보임(메인·설정 창은 가린 채)
#       ⑧ 시작하지 못함(Gemini Live, 키 없음) → 단축키·⌘↩ 모두 열지 않음  ⑨ 실제 마주 그대로
#       ⑩ (MAJU_CAPTIONS_ACTIVE=1 일 때만) 사용자 입력이 5초 쉴 때 데모를 잠깐 앞으로: ⌘↩ 뒤에도 메인 창이 키 창, 끝나면 원래 앞 앱으로
# 사용: scripts/shortcut-captions-check.sh <출력 폴더>   MAJU_DEMO_FROM=dist/Maju.app 이면 패키지한 릴리스 실행 파일로 데모를 만듭니다.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:?출력 폴더}
mkdir -p "$OUT" .build/ui-demo
LOG="$OUT/shortcut-captions-check.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
TOOL=.build/ui-demo/hotkey-tool
for t in hotkey-tool ui-windows ui-ax ui-keys; do swiftc -O -o ".build/ui-demo/$t" "scripts/$t.swift" 2>/dev/null; done
CS=4608 F18=79 STORE=app.maju.Maju.uidemo.hotkey
if ioreg -n Root -d1 | grep -q '"IOConsoleLocked" = Yes'; then say "화면이 잠겨 있어 검사하지 않습니다."; exit 2; fi
demos() { bundle_pids app.maju.Maju.uidemo; }
bundle_pids() {
  osascript -l JavaScript -e 'ObjC.import("AppKit"); function run(args) {
    const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(args[0]);
    return Array.from({length: apps.count}, (_, i) => apps.objectAtIndex(i).processIdentifier).sort((a, b) => a - b).join(" ");
  }' "$1"
}
if [[ -n "$(demos)" ]] || pgrep -f "scripts/hotkey-check.sh" >/dev/null; then
  say "다른 격리 데모(pid $(demos))나 hotkey-check.sh 가 실행 중입니다. 검사 키·검사 저장소가 겹치므로 끝난 뒤 다시 실행하세요."; exit 3
fi
for k in 106 64 79 80; do
  "$TOOL" probe $k $CS | grep -q "status=0 " || { say "⌃⇧F16–F19 중 키 코드 $k 를 다른 프로세스가 쥐고 있어 검사하지 않습니다."; exit 3; }
done
MAJU_DEMO_PREPARE_ONLY=1 scripts/ui-demo.sh
FAILS=0 SKIPS=0 PASSES=0
check() { local what=$1; shift; if "$@"; then say "  PASS  $what"; PASSES=$((PASSES + 1)); else say "  FAIL  $what"; FAILS=$((FAILS + 1)); fi; }
skip() { say "  SKIP  $1"; SKIPS=$((SKIPS + 1)); }
DEMO="" DLOG=""
cleanup() {
  [[ -n "$DEMO" ]] && kill "$DEMO" 2>/dev/null || true
  defaults delete app.maju.Maju.uidemo >/dev/null 2>&1 || true
  defaults delete "$STORE" >/dev/null 2>&1 || true
}
trap cleanup EXIT
defaults delete "$STORE" >/dev/null 2>&1 || true

# 실제 마주 앱 프로세스 (격리 데모와 잠깐 도는 --self-check 는 뺌).
real_maju() { bundle_pids app.maju.Maju; }
REAL_BEFORE=$(real_maju)
FRONT=$("$TOOL" frontmost)
say "실제 마주 pid(건드리지 않음): ${REAL_BEFORE:-없음} · 맨 앞 앱 pid(그대로 둠): $FRONT"

wait_log() { for _ in $(seq 1 $(( $3 * 10 ))); do grep -Eq -- "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
count() { grep -Ec -- "$2" "$1" 2>/dev/null || true; }
launch() { # launch <이름> [추가 인자…] → DEMO, DLOG
  DLOG="$OUT/demo-$1.log"; shift
  MAJU_DEMO_REUSE=1 scripts/ui-demo.sh --demo-hotkey-test --demo-lang=ko --demo-empty --demo-appearance=light "$@" > "$DLOG" 2>&1 &
  DEMO=$!; disown "$DEMO"
  wait_log "$DLOG" "\] (등록|등록하지 못함|꺼짐)" 15 || true
  sleep 1.2
}
quit_demo() {
  "$TOOL" quit "$DEMO" >> "$LOG"
  for _ in {1..60}; do kill -0 "$DEMO" 2>/dev/null || break; sleep 0.1; done
  ! kill -0 "$DEMO" 2>/dev/null && DEMO=""
}
ax() { .build/ui-demo/ui-ax "$DEMO" "$@" >> "$LOG" 2>&1 || say "  (접근성 동작 실패: $*)"; }
windows() { .build/ui-demo/ui-windows "$DEMO" | cut -d' ' -f6- | LC_ALL=C sort | tr '\n' ',' ; }
frame() { .build/ui-demo/ui-windows "$DEMO" | LC_ALL=C awk '$6=="자막" {print $2, $3, $4, $5}'; }
idle_ms() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1e6); exit}'; }
real_running() { [[ "$(osascript -l JavaScript -e 'ObjC.import("AppKit"); String($.NSRunningApplication.runningApplicationsWithBundleIdentifier("app.maju.Maju").count)')" != 0 ]]; }
# 단축키로 시작/정지 한 번. 실제 마주가 실행 중이면 전역 키 대신 ⌘↩ 를 데모 pid 에만 보냅니다.
# 아니면 ⌃⇧F18: 데모가 그 조합을 쥐고 있을 때만, 사용자 입력이 1.2초 이상 쉴 때만 보냅니다 (맨 앞 앱은 그대로).
press() { # press <설명>  → 보냈으면 0
  if real_running; then
    .build/ui-demo/ui-keys "$DEMO" cmd+return >> "$LOG" 2>&1 || true
    say "  보냄: ⌘↩ 데모 pid 에만 ($1) · 실제 마주가 실행 중이라 전역 ⌃⇧F18 대신"; return 0
  fi
  if ! grep -q "\] 등록: ⌃⇧F18" "$DLOG" || ! "$TOOL" probe $F18 $CS | grep -q "status=-9878"; then
    skip "$1 (데모가 ⌃⇧F18 을 쥐고 있지 않아 보내지 않음)"; return 1
  fi
  local i; for i in {1..50}; do [[ $(idle_ms) -ge 1200 ]] && break; sleep 0.2; done
  if [[ $(idle_ms) -lt 1200 ]]; then skip "$1 (사용자 입력이 계속되어 보내지 않음)"; return 1; fi
  local front; front=$("$TOOL" frontmost)
  if [[ " $REAL_BEFORE " == *" $front "* ]]; then skip "$1 (실제 마주가 맨 앞이라 보내지 않음)"; return 1; fi
  if real_running; then skip "$1 (실제 마주가 열려 있어 전역 키 전송을 건너뜀)"; return 1; fi
  osascript -e 'tell application "System Events"' \
    -e 'if exists (first application process whose bundle identifier is "app.maju.Maju") then error "실제 마주가 실행 중"' \
    -e 'key code 79 using {control down, shift down}' -e 'end tell' 2>>"$LOG"
  say "  보냄: ⌃⇧F18 ($1) · 맨 앞 pid $front"
}
session() { # session <running|idle> : 마지막 세션 기록이 그 단계가 될 때까지
  for _ in {1..50}; do [[ "$(grep -E '\] 세션 ' "$DLOG" | tail -1)" == *"세션 $1" ]] && return 0; sleep 0.1; done; return 1
}
not_active() { ! grep -q "마주 활성=true" "$DLOG"; }
front_same() { [[ "$("$TOOL" frontmost)" == "$FRONT" ]] || { FRONT=$("$TOOL" frontmost); return 1; }; }

say "① 처음 실행 → 메인 창을 닫아 창이 하나도 없음 → ⌃⇧F18 → 자막 창만 열림"
launch A
check "데모가 ⌃⇧F18 독점 등록 (기록 + 다른 프로세스는 등록 못 함)" \
  bash -c "grep -q '\] 등록: ⌃⇧F18' '$DLOG' && '$TOOL' probe $F18 $CS | grep -q 'status=-9878'"
check "기본값: 단축키로 시작할 때 자막 창 켬" grep -q "단축키로 시작할 때 자막 창: 켬" "$DLOG"
ax close "Maju"; sleep 0.5
check "창이 하나도 없음 (메뉴 막대 아이콘 없는 데모: 프로세스만 실행 중)" test -z "$(windows)"
FRONT=$("$TOOL" frontmost)
if press "창이 모두 닫힌 채 시작"; then
  session running || true; wait_log "$DLOG" "자막 창 열림" 3 || true; sleep 0.4
  check "세션 running, '자막 창 보이기: 열기' 1회" bash -c "[[ \$(grep -c '자막 창 보이기: 열기 ·' '$DLOG') -eq 1 ]] && grep -q '세션 running' '$DLOG'"
  check "자막 창 하나만 열림, 메인 창은 닫힌 채 (창: $(windows))" test "$(windows)" == "자막,"
  check "열 때 마주는 비활성 (자막 창 열림 · 마주 활성=false)" bash -c "grep -q '자막 창 열림 · 마주 활성=false' '$DLOG'"
  check "맨 앞 앱 그대로 (pid $FRONT)" front_same
fi

say "② 정지 → 자막 창과 마지막 자막이 남음"
sleep 2.5 # 합성 대본 첫 줄이 들어오도록
if press "정지"; then
  session idle || true; sleep 1
  check "정지: 세션 idle, 자막 창 닫힘 기록 없음" bash -c "grep -Eq '(누름|⌘↩) → 정지' '$DLOG' && ! grep -q '자막 창 닫힘' '$DLOG'"
  check "자막 창 그대로 하나" test "$(windows)" == "자막,"
  check "마지막 자막이 자막 창에 남음 (합성 대본 문장)" bash -c "'.build/ui-demo/ui-ax' $DEMO dump | grep -q '좋은 아침입니다'"
  check "자막 창 열기 요청은 여전히 1회 (정지에서는 열지 않음)" test "$(count "$DLOG" "자막 창 보이기")" -eq 1
fi

say "③ 자막 창을 옮겨 둔 채 다시 시작 → 그대로 (중복·위치/크기 초기화 없음)"
ax move "자막" 140 120; sleep 0.5
BEFORE=$(frame)
if press "자막 창이 떠 있을 때 시작"; then
  session running || true; sleep 0.8
  check "'자막 창 보이기: 이미 보임(그대로)'" grep -q "자막 창 보이기: 이미 보임(그대로)" "$DLOG"
  check "위치·크기 그대로 ($BEFORE → $(frame)), 창 하나" bash -c "[[ '$(frame)' == '$BEFORE' && '$(windows)' == '자막,' ]]"
  check "맨 앞 앱 그대로" front_same
fi

say "④ 통역 중 자막 창을 닫음(⇧⌘K, 데모 pid 에만) → 다시 열지 않음, 정지해도 닫힌 채"
.build/ui-demo/ui-keys "$DEMO" cmd+shift+k >> "$LOG" 2>&1 || true
wait_log "$DLOG" "자막 창 닫힘" 3 || true; sleep 1.5
check "닫은 뒤 통역 중에도 닫힌 채 (창: $(windows))" bash -c "grep -q '자막 창 닫힘' '$DLOG' && [[ -z '$(windows)' ]]"
if press "닫은 뒤 정지"; then
  session idle || true; sleep 0.8
  check "정지해도 열지 않음" test -z "$(windows)"
fi
check "데모는 내내 비활성 ('마주 활성=true' 기록 없음)" not_active
check "종료" quit_demo

say "⑤ 설정 › 단축키 스위치 끄기 → 저장, 단축키·⌘↩ 로 시작해도 열지 않음, 다시 실행해도 꺼짐"
launch B --demo-settings --demo-settings-tab=shortcut
wid=$(.build/ui-demo/ui-windows "$DEMO" | LC_ALL=C awk '$6=="단축키" {print $1; exit}')
[[ -n "$wid" ]] && screencapture -x -o -l "$wid" "$OUT/settings-shortcut-captions.png" && say "  → settings-shortcut-captions.png"
ax press "단축키로 통역을 시작할 때 자막 창 열기"
wait_log "$DLOG" "자막 창: 끔" 3 || true
check "스위치 끔 → 검사 저장소에 shortcutStartCaptionsOff = 1" bash -c "[[ \$(defaults read $STORE shortcutStartCaptionsOff 2>/dev/null) == 1 ]]"
ax close "Maju"; sleep 0.4
if press "꺼진 채 시작"; then
  session running || true; sleep 1
  check "꺼진 채 단축키 시작: 자막 창 열지 않음 (창: $(windows))" bash -c "! grep -q '자막 창 보이기' '$DLOG' && [[ '$(windows)' != *자막* ]]"
  press "정지" && session idle || true
fi
.build/ui-demo/ui-keys "$DEMO" cmd+return >> "$LOG" 2>&1 || true
session running || true; sleep 1
check "꺼진 채 ⌘↩ 시작: 열지 않음" bash -c "grep -q '⌘↩ → 시작' '$DLOG' && ! grep -q '자막 창 보이기' '$DLOG' && [[ '$(windows)' != *자막* ]]"
.build/ui-demo/ui-keys "$DEMO" cmd+return >> "$LOG" 2>&1 || true
session idle || true
check "종료" quit_demo
launch C --demo-settings --demo-settings-tab=shortcut
check "다시 실행해도 꺼짐" grep -q "단축키로 시작할 때 자막 창: 끔" "$DLOG"

say "⑥ 다시 켜기 → 저장값 지움 → ⌘↩(데모 pid 에만, 누른 채 자동 반복 3번) 시작 → 자막 창 열림, ⌘↩ 정지 → 남음"
ax press "단축키로 통역을 시작할 때 자막 창 열기"
wait_log "$DLOG" "자막 창: 켬" 3 || true
check "켬 → 저장값 지움" bash -c "! defaults read $STORE shortcutStartCaptionsOff >/dev/null 2>&1"
.build/ui-demo/ui-keys "$DEMO" "cmd+return*3" >> "$LOG" 2>&1 || true
session running || true; wait_log "$DLOG" "자막 창 열림" 3 || true; sleep 0.6
check "누른 채 ⌘↩: 시작 1회, 자동 반복은 무시(무시 $(count "$DLOG" "⌘↩ 누른 채 반복: 무시")개), 통역 중" \
  bash -c "[[ \$(grep -c '⌘↩ → ' '$DLOG') -eq 1 ]] && [[ '$(grep -E '\] 세션 ' "$DLOG" | tail -1)' == *running ]]"
check "⌘↩ 시작: '자막 창 보이기: 열기', 자막 창 하나 (창: $(windows))" \
  bash -c "grep -q '⌘↩ → 시작' '$DLOG' && grep -q '자막 창 보이기: 열기' '$DLOG' && [[ \$(.build/ui-demo/ui-windows $DEMO | LC_ALL=C awk '\$6==\"자막\"' | wc -l) -eq 1 ]]"
.build/ui-demo/ui-keys "$DEMO" cmd+return >> "$LOG" 2>&1 || true
session idle || true; sleep 0.6
check "⌘↩ 정지: 자막 창 남음" bash -c "[[ '$(windows)' == *자막* ]] && ! grep -q '자막 창 닫힘' '$DLOG'"

say "⑦ ⌘H 로 가린 마주(메인·설정·자막 창 있음) → ⌃⇧F18 → 자막 창만 보임"
ax hide; sleep 0.8
check "가린 뒤 보이는 창 없음" test -z "$(windows)"
if press "가린 채 시작"; then
  session running || true; wait_log "$DLOG" "가린 마주에서 자막 창만 열기" 3 || true; sleep 0.8
  check "'자막 창 보이기: 가린 마주에서 자막 창만 열기'" grep -q "가린 마주에서 자막 창만 열기" "$DLOG"
  check "자막 창만 보이고 메인·설정 창은 가린 채 (창: $(windows))" test "$(windows)" == "자막,"
  check "맨 앞 앱 그대로, 마주 비활성" bash -c "[[ \$('$TOOL' frontmost) == $FRONT ]] && ! grep -q '마주 활성=true' '$DLOG'"
  press "정지" && session idle || true
  ax press "메인 창 보기"; sleep 0.8
  check "나중에 '메인 창 보기'로 메인 창을 다시 엶 (창: $(windows))" bash -c "[[ '$(windows)' == *'Maju'* ]]"
fi
check "종료" quit_demo

say "⑧ 시작하지 못함(Gemini Live, 키 없음) → 단축키·⌘↩ 모두 자막 창을 열지 않음"
launch D --demo-scope=3 --demo-no-key
ax close "Maju"; sleep 0.4
if press "시작 실패"; then
  wait_log "$DLOG" "세션 starting" 3 || true; sleep 1.2
  check "단축키: 시작 실패 → 대기, 자막 창 없음" bash -c "grep -Eq '(누름|⌘↩) → 시작' '$DLOG' && ! grep -q '세션 running' '$DLOG' && ! grep -q '자막 창' <(grep -v '단축키로 시작할 때' '$DLOG') && [[ -z '$(windows)' ]]"
fi
.build/ui-demo/ui-keys "$DEMO" cmd+return >> "$LOG" 2>&1 || true
sleep 1.2
check "⌘↩: 시작 실패 → 자막 창 없음" bash -c "grep -q '⌘↩ → 시작' '$DLOG' && ! grep -q '세션 running' '$DLOG' && [[ '$(windows)' != *자막* ]]"
check "종료" quit_demo

if [[ "${MAJU_CAPTIONS_ACTIVE:-0}" == 1 ]]; then
  say "⑩ (선택) 마주가 앞일 때 ⌘↩: 자막 창이 열려도 메인 창이 키 창으로 남음. 사용자 입력이 5초 쉴 때만 데모를 잠깐 앞으로"
  launch E
  for _ in {1..150}; do [[ $(idle_ms) -ge 5000 ]] && break; sleep 0.4; done
  if [[ $(idle_ms) -lt 5000 ]]; then skip "마주가 앞일 때 ⌘↩ (사용자 입력이 계속되어 데모를 앞으로 가져오지 않음)"
  else
    PREV=$("$TOOL" frontmost); ax front; sleep 0.6
    if [[ "$("$TOOL" frontmost)" == "$DEMO" ]]; then
      .build/ui-demo/ui-keys "$DEMO" cmd+return >> "$LOG" 2>&1 || true
      wait_log "$DLOG" "키 창: " 3 || true
      check "앞의 마주에서 ⌘↩: 자막 창 열림, 키 창은 메인 창 그대로 ($(grep '키 창: ' "$DLOG" | tail -1 | sed 's/.*키 창: //'))" \
        bash -c "grep -q '자막 창 보이기: 열기 · 마주 활성=true' '$DLOG' && grep -q '키 창: Maju' '$DLOG'"
      .build/ui-demo/ui-keys "$DEMO" cmd+return >> "$LOG" 2>&1 || true
      session idle || true
    else skip "마주가 앞일 때 ⌘↩ (데모를 앞으로 가져오지 못함)"; fi
    osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $PREV) to true" >/dev/null 2>&1 || true
    sleep 0.4; say "  맨 앞 앱을 pid $PREV 로 되돌림 (지금 $("$TOOL" frontmost))"
  fi
  check "종료" quit_demo
fi

say "⑨ 실제 마주"
REAL_AFTER=$(real_maju)
check "실제 마주 프로세스 그대로 (${REAL_AFTER:-없음})" test "$REAL_BEFORE" == "$REAL_AFTER"
check "실제 마주 설정 도메인에 새 값이 생기지 않음" bash -c "! defaults read app.maju.Maju 2>/dev/null | grep -q shortcutStartCaptionsOff"
for f in "$OUT"/demo-*.log; do say "데모 기록 $(basename "$f"):"; grep "\[hotkey" "$f" | sed 's/^/    /' | tee -a "$LOG" >/dev/null; done
say "결과: 통과 $PASSES 개 · 실패 $FAILS 개 · 건너뜀 $SKIPS 개 · 기록 $OUT"
exit $(( FAILS > 0 ))
