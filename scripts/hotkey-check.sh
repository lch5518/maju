#!/usr/bin/env bash
# 전역 단축키 OS 수준 검사 (실제 Carbon 등록 · 실제 macOS 키 전달 · 다른 앱이 맨 앞인 상태).
#
# - 격리 데모(scripts/ui-demo.sh, 번들 app.maru.Maru.uidemo)를 --demo-hotkey-test 로 띄웁니다. 데모는 검사 전용 조합
#   ⌃⌥⇧⌘F17 / F18 / F19 만 후보로 쓰므로 실제 사용자 조합(⌃⌥⇧⌘↩ · M · J)을 등록하지 않습니다.
#   합성 엔진·합성 입력만 쓰고 마이크·네트워크·Keychain·사용자 설정을 건드리지 않습니다.
# - 실행 중인 실제 마루(app.maru.Maru)에는 키 입력·종료 요청을 보내지 않고, 끝날 때 같은 pid 로 살아 있는지 확인합니다.
# - 키 입력은 System Events 로 보냅니다(실측: 셸 도구의 CGEvent.post 는 macOS 27.2 에서 Carbon 단축키를 일으키지 않음).
#   검사용 앞 창(hotkey-tool front)이 맨 앞일 때만 보내고, 아니면 보내지 않고 실패로 기록합니다. 끝나면 원래 앞 앱으로 돌립니다.
# - 이 셸을 띄운 앱(터미널)에 손쉬운 사용·System Events 자동화 허용이 필요합니다. 검사 도구에만 필요하며 마루 기능에는 필요 없습니다.
#
# 순서: ① 다른 프로세스가 F17 독점 등록 → 데모가 F17 을 건너뛰고 F18 등록 ② 앞 창이 활성인 채 F18 을 누른 채(keyDown 반복) 놓기 → 시작 1회
#       ③ F18 한 번 → 정지 ④ F17 → 점유 프로세스만 받음
#       (②에서 듣기 전용 세션 이벤트 탭으로 F18 keyDown 이 실제로 여러 번(자동 반복 표시) 지나갔는지 셉니다)
#       ⑤ 대조군: F19(아무도 등록 안 함) 한 번 → 앞 창이 받음(앞 창에 실제로 키보드 입력이 감)
#       ⑥ 설정의 켜기 스위치를 접근성으로 끔 → F18 해제 확인 → 다시 켬 ⑦ 데모에 종료 요청 → F18 해제 확인
# 결과: <출력 폴더>/hotkey-check.log (항목별 PASS/FAIL), demo.log, front.log, hold-*.log, settings-shortcut.png, menu-shortcut.png
# 사용: scripts/hotkey-check.sh <출력 폴더>      MARU_DEMO_FROM=dist/Maru.app 이면 패키지한 릴리스 실행 파일로 데모를 만듭니다.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:?출력 폴더}
mkdir -p "$OUT" .build/ui-demo
TOOL=.build/ui-demo/hotkey-tool
swiftc -O -o "$TOOL" scripts/hotkey-tool.swift 2>/dev/null
for t in ui-windows ui-ax; do swiftc -O -o ".build/ui-demo/$t" "scripts/$t.swift" 2>/dev/null; done
MARU_DEMO_PREPARE_ONLY=1 scripts/ui-demo.sh
LOG="$OUT/hotkey-check.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
FAILS=0 SKIPS=0
check() { # check <설명> <명령…>
  local what=$1; shift
  if "$@"; then say "  PASS  $what"; else say "  FAIL  $what"; FAILS=$((FAILS + 1)); fi
}
skip() { say "  SKIP  $1"; SKIPS=$((SKIPS + 1)); }
F17=64 F18=79 F19=80
PIDS=()
cleanup() {
  for p in "${PIDS[@]:-}"; do [[ -n "$p" ]] && kill "$p" 2>/dev/null || true; done
  if [[ -n "${PREV:-}" && "$PREV" != -1 ]]; then
    osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $PREV) to true" >/dev/null 2>&1 || true
  fi
  defaults delete app.maru.Maru.uidemo >/dev/null 2>&1 || true
}
trap cleanup EXIT

real_maru() { pgrep -f "Contents/MacOS/Maru" | while read -r p; do ps -o command= -p "$p" | grep -q MaruUIDemo || echo "$p"; done | sort | tr '\n' ' '; }
REAL_BEFORE=$(real_maru)
PREV=$("$TOOL" frontmost)
say "실제 마루 pid(건드리지 않음): ${REAL_BEFORE:-없음} · 시작 때 맨 앞 앱 pid: $PREV"

hold_proc() { # hold_proc <이름> <키 코드> → HOLD_PID
  "$TOOL" hold "$1" "$2" > "$OUT/hold-$1.log" 2>&1 &
  HOLD_PID=$!; disown "$HOLD_PID"; PIDS+=("$HOLD_PID")
  for _ in {1..40}; do grep -q "register" "$OUT/hold-$1.log" 2>/dev/null && break; sleep 0.1; done
}
wait_log() { # wait_log <파일> <패턴> <초>
  for _ in $(seq 1 $(( $3 * 10 ))); do grep -q -- "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done
  return 1
}
count() { grep -c -- "$2" "$1" 2>/dev/null || true; }
frontmost_is_front() { [[ "$("$TOOL" frontmost)" == "$FP" ]]; }
# 검사하는 동안 사용자가 다른 앱을 앞으로 가져오면 한 번만 다시 앞으로 가져옵니다(계속 빼앗지 않음).
ensure_front() {
  frontmost_is_front && return 0
  say "  (맨 앞이 바뀜: pid $("$TOOL" frontmost). 검사용 앞 창을 한 번 다시 앞으로)"
  for _ in {1..5}; do
    osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $FP) to true" >/dev/null 2>&1 || true
    sleep 0.3
    frontmost_is_front && return 0
  done
  return 1
}
# 키를 보낸 뒤 맨 앞 확인: 검사용 앞 창이면 PASS, 마루 데모면 FAIL(포커스를 가져감), 다른 앱이면 SKIP(사용자 조작).
front_after() {
  local now; now=$("$TOOL" frontmost)
  if [[ "$now" == "$FP" ]]; then say "  PASS  $1"
  elif [[ "$now" == "$DEMO" ]]; then say "  FAIL  $1 (마루 데모가 맨 앞)"; FAILS=$((FAILS + 1))
  else skip "$1 (맨 앞이 다른 앱 pid $now 로 바뀜: 검사 밖의 조작)"; fi
}

# 검사용 앞 창이 맨 앞일 때만 System Events 로 ⌃⌥⇧⌘+키를 보냅니다.
tap() {
  osascript - "$FP" "$1" <<'AS'
on run argv
  set fp to (item 1 of argv) as integer
  set k to (item 2 of argv) as integer
  tell application "System Events"
    if (unix id of first process whose frontmost is true) is not fp then error "검사용 앞 창이 맨 앞이 아니라 보내지 않음"
    key code k using {command down, option down, control down, shift down}
  end tell
end run
AS
}
# 누른 채 있기: 수정 키와 키를 누르고, 놓기 전에 keyDown 을 n 번 더 보낸 뒤 놓습니다 (오류가 나도 반드시 놓음).
hold_key() {
  osascript - "$FP" "$1" "$2" <<'AS'
on run argv
  set fp to (item 1 of argv) as integer
  set k to (item 2 of argv) as integer
  set n to (item 3 of argv) as integer
  tell application "System Events"
    if (unix id of first process whose frontmost is true) is not fp then error "검사용 앞 창이 맨 앞이 아니라 보내지 않음"
    try
      key down {command, option, control, shift}
      key down k
      repeat n times
        delay 0.08
        key down k
      end repeat
      delay 0.2
      key up k
      key up {command, option, control, shift}
    on error e
      key up k
      key up {command, option, control, shift}
      error e
    end try
  end tell
end run
AS
}

say "① 다른 프로세스가 ⌃⌥⇧⌘F17 독점 등록 → 데모는 F17 을 건너뛰고 F18"
hold_proc F17 $F17; H17=$HOLD_PID
check "점유 프로세스가 ⌃⌥⇧⌘F17 독점 등록 (status=0)" grep -q "status=0" "$OUT/hold-F17.log"
MARU_DEMO_REUSE=1 scripts/ui-demo.sh --demo-hotkey-test --demo-empty --demo-settings --demo-settings-tab=shortcut \
  --demo-menu --demo-appearance=light > "$OUT/demo.log" 2>&1 &
DEMO=$!; disown "$DEMO"; PIDS+=("$DEMO")
wait_log "$OUT/demo.log" "등록" 15 || true
say "  데모: $(grep -m1 '등록' "$OUT/demo.log" || echo '(등록 기록 없음)')"
check "데모가 ⌃⌥⇧⌘F18 등록, F17 은 '다른 앱이 이미 등록함'으로 건너뜀" \
  grep -q "등록: ⌃⌥⇧⌘F18 (건너뜀: ⌃⌥⇧⌘F17 다른 앱이 이미 등록함)" "$OUT/demo.log"
sleep 1.5
WID=$(.build/ui-demo/ui-windows "$DEMO" | awk '$6=="단축키"{print $1; exit}')
[[ -n "$WID" ]] && screencapture -x -o -l "$WID" "$OUT/settings-shortcut.png" && say "  → settings-shortcut.png" || true
WID=$(.build/ui-demo/ui-windows "$DEMO" | awk '$6=="메뉴"{print $1; exit}')
[[ -n "$WID" ]] && screencapture -x -o -l "$WID" "$OUT/menu-shortcut.png" && say "  → menu-shortcut.png" || true

say "② 다른 앱(검사용 앞 창)이 맨 앞인 채로 F18 을 누른 채 keyDown 4번 더 → 시작 1회"
"$TOOL" front > "$OUT/front.log" 2>&1 &
FP=$!; disown "$FP"; PIDS+=("$FP")
sleep 0.8
for _ in {1..10}; do
  osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $FP) to true" >/dev/null 2>&1 || true
  sleep 0.3
  frontmost_is_front && break
done
if ! frontmost_is_front; then
  say "  FAIL  검사용 앞 창을 맨 앞으로 만들지 못해 키 입력 검사를 건너뜀 (맨 앞: $("$TOOL" frontmost))"
  FAILS=$((FAILS + 1))
else
  say "  검사용 앞 창 pid $FP 가 맨 앞"
  BEFORE=$(count "$OUT/demo.log" "누름 →")
  "$TOOL" listen 3 $F18 > "$OUT/listen-F18.log" 2>&1 &
  LP=$!; disown "$LP"; PIDS+=("$LP")
  wait_log "$OUT/listen-F18.log" "listen ready" 3 || true
  hold_key $F18 4 2>>"$LOG" || say "  (키 입력 거부)"
  wait_log "$OUT/demo.log" "세션 running" 5 || true
  sleep 0.3
  check "F18 누른 채: 시작 1회 (누름 기록 $(( $(count "$OUT/demo.log" "누름 →") - BEFORE ))개)" \
    test "$(( $(count "$OUT/demo.log" "누름 → 시작") ))" -eq 1
  check "누를 때 마루는 비활성, 맨 앞은 검사용 앞 창" grep -q "누름 → 시작 · 마루 활성=false · 맨 앞=hotkey-tool($FP)" "$OUT/demo.log"
  check "세션 starting → running" grep -q "세션 running" "$OUT/demo.log"
  check "앞 창은 F18 키를 받지 않음 (단축키가 가져감)" bash -c "! grep -q 'code=$F18' '$OUT/front.log'"
  front_after "누른 뒤에도 맨 앞은 검사용 앞 창"
  say "  이벤트 탭이 본 F18: keyDown $(count "$OUT/listen-F18.log" "keyDown") 개(그중 자동 반복 $(count "$OUT/listen-F18.log" "autorepeat=true") 개), keyUp $(count "$OUT/listen-F18.log" "keyUp") 개"
  say "  데모가 받은 단축키: 누름 → 시작 $(count "$OUT/demo.log" "누름 → 시작") 개 · 누른 채 반복 무시 $(count "$OUT/demo.log" "누른 채 반복") 개 · 놓음 $(count "$OUT/demo.log" "놓음") 개"
  check "누른 채 반복이 실제로 지나감 (이벤트 탭: keyDown 5개 이상, 자동 반복 4개 이상)" \
    bash -c "[[ \$(grep -c keyDown '$OUT/listen-F18.log') -ge 5 && \$(grep -c autorepeat=true '$OUT/listen-F18.log') -ge 4 ]]"

  say "③ F18 한 번 → 정지"
  sleep 2
  ensure_front || skip "검사용 앞 창을 다시 앞으로 가져오지 못함"
  tap $F18 2>>"$LOG" || say "  (키 입력 거부)"
  wait_log "$OUT/demo.log" "세션 idle.*" 5 || true
  sleep 0.5
  check "F18 한 번: 정지 1회" test "$(count "$OUT/demo.log" "누름 → 정지")" -eq 1
  for _ in {1..50}; do awk '/누름 → 정지/{f=1} f && /세션 idle/{ok=1} END{exit !ok}' "$OUT/demo.log" && break; sleep 0.1; done
  check "세션 stopping → idle" bash -c "awk '/누름 → 정지/{f=1} f && /세션 idle/{ok=1} END{exit !ok}' '$OUT/demo.log'"
  check "앞 창은 여전히 F18 키를 받지 않음" bash -c "! grep -q 'code=$F18' '$OUT/front.log'"
  front_after "맨 앞은 여전히 검사용 앞 창"

  say "④ F17(다른 프로세스가 독점) → 점유 프로세스만 받음"
  N=$(count "$OUT/demo.log" "누름 →")
  ensure_front || skip "검사용 앞 창을 다시 앞으로 가져오지 못함"
  tap $F17 2>>"$LOG" || say "  (키 입력 거부)"
  sleep 0.6
  check "점유 프로세스가 F17 누름·놓음을 받음" grep -q "F17 hotkey pressed" "$OUT/hold-F17.log"
  check "데모는 F17 에 반응하지 않음" test "$(count "$OUT/demo.log" "누름 →")" -eq "$N"

  say "⑤ 대조군: F19(아무도 등록 안 함) 한 번 → 앞 창이 받음"
  if ensure_front; then
    tap $F19 2>>"$LOG" || say "  (키 입력 거부)"
    sleep 0.5
    check "앞 창이 F19 keyDown 을 받음 (앞 창에 실제로 키보드 입력이 감)" grep -q "keyDown code=$F19" "$OUT/front.log"
  else
    skip "대조군 F19: 검사용 앞 창을 다시 앞으로 가져오지 못해 보내지 않음"
  fi
  check "검사 중 앞 창이 마루 데모에게 활성을 빼앗기지 않음" bash -c "! grep -q 'resigned active (맨 앞=Maru' '$OUT/front.log'"
  OTHER=$(grep -c "resigned active" "$OUT/front.log" || true)
  [[ "$OTHER" -gt 0 ]] && say "  참고: 검사 중 다른 앱이 맨 앞이 된 적 $OTHER 번 ($(grep -o '맨 앞=[^)]*' "$OUT/front.log" | sort -u | tr '\n' ' '))"
fi

say "⑥ 설정의 켜기 스위치를 접근성으로 끔 → F18 해제, 다시 켬 → 다시 등록"
.build/ui-demo/ui-ax "$DEMO" press "다른 앱에서도 단축키로 시작/정지" >> "$LOG" 2>&1 || true
wait_log "$OUT/demo.log" "꺼짐: 등록 해제" 3 || true
check "끄면 등록 해제 기록" grep -q "꺼짐: 등록 해제" "$OUT/demo.log"
hold_proc F18off $F18; kill "$HOLD_PID" 2>/dev/null || true
check "끈 뒤 다른 프로세스가 ⌃⌥⇧⌘F18 독점 등록 가능 (status=0)" grep -q "status=0" "$OUT/hold-F18off.log"
sleep 0.3
.build/ui-demo/ui-ax "$DEMO" press "다른 앱에서도 단축키로 시작/정지" >> "$LOG" 2>&1 || true
sleep 0.5
check "다시 켜면 ⌃⌥⇧⌘F18 다시 등록" test "$(count "$OUT/demo.log" "등록: ⌃⌥⇧⌘F18")" -ge 2
[[ -n "${FP:-}" ]] && front_after "스위치를 바꾸는 동안에도 맨 앞은 검사용 앞 창"

say "⑦ 데모에 종료 요청 → 종료 때 해제"
"$TOOL" quit "$DEMO" >> "$LOG"
for _ in {1..50}; do kill -0 "$DEMO" 2>/dev/null || break; sleep 0.1; done
check "데모가 종료하면서 등록 해제 기록" grep -q "종료: 등록 해제" "$OUT/demo.log"
hold_proc F18exit $F18; kill "$HOLD_PID" 2>/dev/null || true
check "종료 뒤 다른 프로세스가 ⌃⌥⇧⌘F18 독점 등록 가능 (status=0)" grep -q "status=0" "$OUT/hold-F18exit.log"
kill "$H17" 2>/dev/null || true

REAL_AFTER=$(real_maru)
check "실제 마루 프로세스는 그대로 (${REAL_AFTER:-없음})" test "$REAL_BEFORE" == "$REAL_AFTER"
say "데모 기록:"; grep "\[hotkey" "$OUT/demo.log" | sed 's/^/    /' | tee -a "$LOG"
say "앞 창 기록:"; sed 's/^/    /' "$OUT/front.log" 2>/dev/null | tee -a "$LOG" || true
say "점유 프로세스(F17) 기록:"; sed 's/^/    /' "$OUT/hold-F17.log" | tee -a "$LOG"
say "결과: 실패 $FAILS 개 · 건너뜀 $SKIPS 개 · 기록 $OUT"
exit $(( FAILS > 0 ))
