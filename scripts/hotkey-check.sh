#!/usr/bin/env bash
# 전역 단축키 OS 수준 검사 (실제 Carbon 등록 · 실제 macOS 키 전달 · 다른 앱이 맨 앞인 상태 · 설정 기록기).
#
# - 격리 데모(scripts/ui-demo.sh, 번들 app.maru.Maru.uidemo)를 --demo-hotkey-test 로 띄웁니다. 데모는 검사 전용 키
#   ⌃⇧F16–F19 만 등록하고(처음 기본값 ⌃⇧F18), 실제 기본 ⌃⇧↩ 는 등록하지 않습니다(선택 단계 ⑪ 제외).
#   합성 엔진·합성 입력만 쓰고 마이크·네트워크·Keychain·사용자 설정을 건드리지 않습니다. 단축키 설정은 별도 검사 저장소
#   app.maru.Maru.uidemo.hotkey 에만 쓰고(다시 실행 검사용), 시작과 끝에 지웁니다.
# - 실행 중인 실제 마루(app.maru.Maru)에는 키 입력·종료 요청을 보내지 않고, 끝날 때 같은 pid 로 살아 있는지 확인합니다.
# - 키 입력은 System Events 로 보냅니다(실측: 셸 도구의 CGEvent.post 는 macOS 27.2 에서 Carbon 단축키를 일으키지 않음).
#   보낼 대상 창(검사용 앞 창 또는 데모)이 맨 앞일 때만 보내고, 아니면 보내지 않습니다. 끝나면 원래 앞 앱으로 돌립니다.
# - 이 셸을 띄운 앱에 손쉬운 사용·System Events 자동화 허용이 필요합니다(입력 모니터링은 ②의 참고 계수에만).
#   검사 도구에만 필요하며 마루 기능에는 필요 없습니다.
#
# 순서: ① 다른 프로세스가 ⌃⇧F18 독점 → 처음 실행한 데모는 '등록하지 못함'(다른 조합으로 바꾸지 않음) → 놓은 뒤 다시 확인
#       ② 다른 앱(검사용 앞 창)이 맨 앞인 채 ⌃⇧F18 을 누른 채 있기 → 시작 1회·놓음, 다시 → 정지 (마루는 비활성 유지)
#       ③ 설정 기록기: ⌃⇧F19 로 바꿈(새 조합 등록 뒤 F18 해제) → 지금 조합을 누르면 '그대로'(통역 안 바뀜)
#          → ⌘↩ 는 마루 안 단축키라 거절(통역 안 바뀜) → esc 취소 → macOS 단축키 ⇧⌘/ (참고)
#       ④ 다른 앱이 독점한 ⌃⇧F17 을 기록하려 누름 → 그 앱만 받고 데모는 그대로, esc 취소
#       ⑤ 다른 프로세스가 ⌃⇧F18 독점 중 '기본값으로' → 실패, ⌃⇧F19 는 다른 앱이 앞일 때 그대로 시작/정지
#       ⑥ 종료 → F19 해제, 다시 실행 → 저장된 ⌃⇧F19 등록  ⑦ 끄기 → 해제, 다시 실행해도 꺼짐, 켜기 → 등록
#       ⑧ 점유를 풀고 '기본값으로' → ⌃⇧F18, 다른 앱이 앞일 때 시작/정지  ⑨ 종료 → 해제, 실제 마루 그대로
#       ⑩ 실제 기본 ⌃⇧↩ 가 지금 독점 등록 가능한지 한 번 시도하고 곧바로 해제
#       ⑪ (MARU_HOTKEY_REAL_DEFAULT=1 일 때만) 처음 실행한 데모가 실제 기본 ⌃⇧↩ 를 등록하고 다른 앱이 앞일 때 시작/정지
# 결과: <출력 폴더>/hotkey-check.log (항목별 PASS/FAIL/SKIP), demo-*.log, front.log, hold-*.log, 스크린샷
# 사용: scripts/hotkey-check.sh <출력 폴더>      MARU_DEMO_FROM=dist/Maru.app 이면 패키지한 릴리스 실행 파일로 데모를 만듭니다.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:?출력 폴더}
mkdir -p "$OUT" .build/ui-demo
TOOL=.build/ui-demo/hotkey-tool
swiftc -O -o "$TOOL" scripts/hotkey-tool.swift 2>/dev/null
for t in ui-windows ui-ax ui-keys; do swiftc -O -o ".build/ui-demo/$t" "scripts/$t.swift" 2>/dev/null; done
MARU_DEMO_PREPARE_ONLY=1 scripts/ui-demo.sh
LOG="$OUT/hotkey-check.log"; : > "$LOG"
if ioreg -n Root -d1 | grep -q '"IOConsoleLocked" = Yes'; then
  echo "화면이 잠겨 있어 검사하지 않습니다 (키 입력·창 활성화·접근성이 실제처럼 동작하지 않음)." | tee -a "$LOG"; exit 2
fi
STORE=app.maru.Maru.uidemo.hotkey
defaults delete "$STORE" >/dev/null 2>&1 || true
say() { echo "$*" | tee -a "$LOG"; }
FAILS=0 SKIPS=0 PASSES=0
check() { # check <설명> <명령…>
  local what=$1; shift
  if "$@"; then say "  PASS  $what"; PASSES=$((PASSES + 1)); else say "  FAIL  $what"; FAILS=$((FAILS + 1)); fi
}
skip() { say "  SKIP  $1"; SKIPS=$((SKIPS + 1)); }
CS=4608            # Carbon ⌃⇧ (controlKey | shiftKey)
F16=106 F17=64 F18=79 F19=80 RET=36 ESC=53 SLASH=44
PIDS=()
DEMO="" FP=""
cleanup() {
  for p in "${PIDS[@]:-}"; do [[ -n "$p" ]] && kill "$p" 2>/dev/null || true; done
  if [[ -n "${PREV:-}" && "$PREV" != -1 ]]; then
    osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $PREV) to true" >/dev/null 2>&1 || true
  fi
  defaults delete app.maru.Maru.uidemo >/dev/null 2>&1 || true
  defaults delete "$STORE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

real_maru() { pgrep -f "Contents/MacOS/Maru" | while read -r p; do ps -o command= -p "$p" | grep -q MaruUIDemo || echo "$p"; done | sort | tr '\n' ' '; }
REAL_BEFORE=$(real_maru)
PREV=$("$TOOL" frontmost)
say "실제 마루 pid(건드리지 않음): ${REAL_BEFORE:-없음} · 시작 때 맨 앞 앱 pid: $PREV"

wait_log() { # wait_log <파일> <패턴(ERE)> <초>
  for _ in $(seq 1 $(( $3 * 10 ))); do grep -Eq -- "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done
  return 1
}
count() { grep -Ec -- "$2" "$1" 2>/dev/null || true; }
hold_proc() { # hold_proc <이름> <키 코드> → HOLD_PID (⌃⇧ + 키를 독점 등록한 다른 프로세스)
  "$TOOL" hold "$1" "$2" "$CS" > "$OUT/hold-$1.log" 2>&1 &
  HOLD_PID=$!; disown "$HOLD_PID"; PIDS+=("$HOLD_PID")
  for _ in {1..40}; do grep -q "register" "$OUT/hold-$1.log" 2>/dev/null && break; sleep 0.1; done
}
probe_free() { "$TOOL" probe "$1" "$2" | tee -a "$LOG" | grep -q "status=0 "; }
launch_demo() { # launch_demo <기록 파일> [추가 인자…] → DEMO
  local log=$1; shift
  MARU_DEMO_REUSE=1 scripts/ui-demo.sh --demo-hotkey-test --demo-empty --demo-settings --demo-settings-tab=shortcut \
    --demo-menu --demo-appearance=light "$@" > "$log" 2>&1 &
  DEMO=$!; disown "$DEMO"; PIDS+=("$DEMO")
  wait_log "$log" "\] (등록|등록하지 못함|꺼짐)" 15 || true
  sleep 1.2
}
quit_demo() { # quit_demo <기록 파일>
  "$TOOL" quit "$DEMO" >> "$LOG"
  for _ in {1..60}; do kill -0 "$DEMO" 2>/dev/null || break; sleep 0.1; done
  ! kill -0 "$DEMO" 2>/dev/null
}
ax() { .build/ui-demo/ui-ax "$DEMO" "$@" >> "$LOG" 2>&1 || say "  (접근성 동작 실패: $*)"; }
shot() { # shot <창 제목> <파일>
  # LC_ALL=C: macOS awk 는 지역 설정의 정렬 규칙으로 비교해 서로 다른 한글 제목도 같다고 봅니다(실측: "메뉴" == "단축키").
  local wid; wid=$(.build/ui-demo/ui-windows "$DEMO" | LC_ALL=C awk -v t="$1" '$6==t {print $1; exit}')
  [[ -n "$wid" ]] && screencapture -x -o -l "$wid" "$OUT/$2" && say "  → $2" || say "  (창 '$1' 을 찾지 못해 $2 를 찍지 못함)"
}
frontmost_is() { [[ "$("$TOOL" frontmost)" == "$1" ]]; }
# 대상(검사용 앞 창 또는 데모)을 맨 앞으로. 사용자가 다른 앱을 앞으로 가져오면 몇 번만 다시 시도합니다(계속 빼앗지 않음).
bring_front() { # bring_front <pid> <demo|front>
  frontmost_is "$1" && return 0
  for _ in {1..6}; do
    if [[ "$2" == demo ]]; then ax front; else
      osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $1) to true" >/dev/null 2>&1 || true
    fi
    sleep 0.35
    frontmost_is "$1" && return 0
  done
  return 1
}
# 키를 보낸 뒤 맨 앞 확인: 검사용 앞 창이면 PASS, 마루 데모면 FAIL(포커스를 가져감), 다른 앱이면 SKIP(사용자 조작).
front_after() {
  local now; now=$("$TOOL" frontmost)
  if [[ "$now" == "$FP" ]]; then say "  PASS  $1"; PASSES=$((PASSES + 1))
  elif [[ "$now" == "$DEMO" ]]; then say "  FAIL  $1 (마루 데모가 맨 앞)"; FAILS=$((FAILS + 1))
  else skip "$1 (맨 앞이 다른 앱 pid $now 로 바뀜: 검사 밖의 조작)"; fi
}
# 대상 pid 가 맨 앞일 때만 System Events 로 키 하나. 수정 키: cs(⌃⇧) | cmd(⌘) | sc(⇧⌘) | ctrl(⌃) | none
tap() { # tap <대상 pid> <키 코드> <수정 키>
  osascript - "$1" "$2" "$3" <<'AS'
on run argv
  set p to (item 1 of argv) as integer
  set k to (item 2 of argv) as integer
  set m to item 3 of argv
  tell application "System Events"
    if (unix id of first process whose frontmost is true) is not p then error "대상이 맨 앞이 아니라 보내지 않음"
    if m is "cs" then
      key code k using {control down, shift down}
    else if m is "cmd" then
      key code k using {command down}
    else if m is "sc" then
      key code k using {shift down, command down}
    else if m is "ctrl" then
      key code k using {control down}
    else
      key code k
    end if
  end tell
end run
AS
}
# 누른 채 있기: ⌃⇧ 와 키를 누르고, 놓기 전에 keyDown 을 n 번 더 보낸 뒤 놓습니다 (오류가 나도 반드시 놓음).
hold_key() { # hold_key <대상 pid> <키 코드> <n>
  osascript - "$1" "$2" "$3" <<'AS'
on run argv
  set p to (item 1 of argv) as integer
  set k to (item 2 of argv) as integer
  set n to (item 3 of argv) as integer
  tell application "System Events"
    if (unix id of first process whose frontmost is true) is not p then error "대상이 맨 앞이 아니라 보내지 않음"
    try
      key down {control, shift}
      key down k
      repeat n times
        delay 0.08
        key down k
      end repeat
      delay 0.2
      key up k
      key up {control, shift}
    on error e
      key up k
      key up {control, shift}
      error e
    end try
  end tell
end run
AS
}
# 데모 기록에서 지금 데모가 쥐고 있는 조합이 <표기>인지 (마지막 등록·바꿈·해제 기록 기준).
# 데모가 쥐고 있지 않은 조합은 다른 프로세스(예: 실행 중인 실제 마루)가 받으므로 절대 보내지 않습니다.
demo_holds() { # demo_holds <기록 파일> <표기>
  local last; last=$(grep -E "\] (등록: |바꿈: |등록하지 못함: |꺼짐: |종료: )" "$1" | tail -1)
  [[ "$last" == *"] 등록: $2" || "$last" == *"→ $2 ("* ]]
}
# 다른 앱(검사용 앞 창)이 맨 앞일 때 ⌃⇧+키 한 번 → 데모 세션이 <단계>가 되는지.
background_tap() { # background_tap <기록 파일> <키 코드> <시작|정지> <설명> <조합 표기>
  local log=$1 key=$2 action=$3 what=$4 label=$5 before
  if ! demo_holds "$log" "$label"; then skip "$what (데모가 $label 를 쥐고 있지 않아 보내지 않음)"; return; fi
  if ! bring_front "$FP" front; then skip "$what (검사용 앞 창을 앞으로 가져오지 못해 보내지 않음)"; return; fi
  before=$(count "$log" "누름 → $action")
  # 보내기 직전에 다른 앱이 앞으로 오면 System Events 가 거부합니다: 한 번 다시 앞으로 가져와 보내고, 그래도 안 되면 SKIP.
  if ! tap "$FP" "$key" cs 2>>"$LOG"; then
    if ! bring_front "$FP" front || ! tap "$FP" "$key" cs 2>>"$LOG"; then
      skip "$what (검사용 앞 창이 맨 앞이 아니어서 키를 보내지 않음: 맨 앞 pid $("$TOOL" frontmost))"; return
    fi
  fi
  local target; [[ $action == 시작 ]] && target="세션 running" || target="세션 idle"
  for _ in {1..50}; do [[ $(count "$log" "누름 → $action") -gt $before ]] && break; sleep 0.1; done
  sleep 0.6
  check "$what: 누름 → $action 1회 (마루 비활성, 맨 앞은 검사용 앞 창)" \
    bash -c "[[ \$(grep -c '누름 → $action · 마루 활성=false · 맨 앞=hotkey-tool($FP)' '$log') -eq \$(( $before + 1 )) ]]"
  check "$what: $target" bash -c "awk '/누름 → $action/{f=1; ok=0} f && /$target/{ok=1} END{exit !ok}' '$log'"
  front_after "$what: 누른 뒤에도 맨 앞은 검사용 앞 창"
}
# 데모를 맨 앞으로 가져와 기록기 단추를 접근성으로 누름.
start_recording() { # start_recording <기록 파일>
  bring_front "$DEMO" demo || return 1
  local before; before=$(count "$1" "기록 시작")
  ax press "전역 단축키"
  for _ in {1..20}; do [[ $(count "$1" "기록 시작") -gt $before ]] && return 0; sleep 0.1; done
  return 1
}

# 사전 확인: 검사 전용 키를 다른 프로세스(다른 검사 등)가 쥐고 있으면 그쪽으로 키가 가므로 아무것도 보내지 않고 끝냅니다.
for k in $F16 $F17 $F18 $F19; do
  if ! "$TOOL" probe "$k" "$CS" | tee -a "$LOG" | grep -q "status=0 "; then
    say "검사 전용 키(⌃⇧ 키 코드 $k)를 다른 프로세스가 쥐고 있어 검사하지 않습니다 (키를 보내지 않음)."; exit 2
  fi
done
REAL_FREE=0
"$TOOL" probe $RET $CS | tee -a "$LOG" | grep -q "status=0 " && REAL_FREE=1

say "⓪ 깨진 저장값(keyCode 70000)으로 실행: 데모 번들(app.maru.Maru.uidemo 도메인)의 --self-check 는 실제 앱 설정 경로로 읽음"
HEX=$(printf '{"keyCode":70000,"modifiers":4608}' | xxd -p | tr -d '\n')
defaults write app.maru.Maru.uidemo toggleShortcut -data "$HEX"
set +e
.build/ui-demo/MaruUIDemo.app/Contents/MacOS/Maru --self-check > "$OUT/selfcheck-invalid.out" 2>&1; SC=$?
set -e
defaults delete app.maru.Maru.uidemo >/dev/null 2>&1 || true
say "  $(grep '^전역 단축키' "$OUT/selfcheck-invalid.out" || echo "(전역 단축키 줄 없음, 종료 코드 $SC)")"
check "깨진 저장값에서도 멈추지 않음 (종료 코드 0, 이전 빌드는 133 SIGTRAP)" test "$SC" -eq 0
check "깨진 저장값은 기본 ⌃⇧↩ 로" grep -q "^전역 단축키 (등록 검사 안 함): ⌃⇧↩ (기본)" "$OUT/selfcheck-invalid.out"

# 검사용 앞 창 (다른 프로세스)
"$TOOL" front > "$OUT/front.log" 2>&1 &
FP=$!; disown "$FP"; PIDS+=("$FP")
sleep 0.8

say "① 다른 프로세스가 ⌃⇧F18(검사용 기본값) 독점 → 처음 실행한 데모는 '등록하지 못함', 다른 조합으로 바꾸지 않음"
hold_proc F18 $F18; H18=$HOLD_PID
check "점유 프로세스가 ⌃⇧F18 독점 등록 (status=0)" grep -q "status=0" "$OUT/hold-F18.log"
D1="$OUT/demo-1.log"
launch_demo "$D1"
say "  데모: $(grep -m1 -E '\] (등록|등록하지 못함)' "$D1" || echo '(등록 기록 없음)')"
check "데모: '등록하지 못함: ⌃⇧F18 다른 앱이 이미 독점 등록함'" grep -q "등록하지 못함: ⌃⇧F18 다른 앱이 이미 독점 등록함" "$D1"
check "데모: 다른 조합을 대신 등록하지 않음 ('등록:' 기록 없음)" bash -c "! grep -q '\] 등록: ' '$D1'"
check "⌃⇧F19·⌃⇧F17 은 여전히 비어 있음 (데모가 몰래 차지하지 않음)" bash -c "'$TOOL' probe $F19 $CS | grep -q 'status=0 ' && '$TOOL' probe $F17 $CS | grep -q 'status=0 '"
shot "단축키" settings-shortcut-unavailable.png
shot "메뉴" menu-shortcut-unavailable.png
kill "$H18" 2>/dev/null || true; sleep 0.3
ax press "다시 확인"
wait_log "$D1" "\] 등록: ⌃⇧F18" 3 || true
check "점유를 풀고 '다시 확인' → ⌃⇧F18 등록" grep -q "\] 등록: ⌃⇧F18" "$D1"
shot "단축키" settings-shortcut.png
shot "메뉴" menu-shortcut.png

say "② 다른 앱(검사용 앞 창)이 맨 앞인 채로 ⌃⇧F18 을 누른 채 keyDown 4번 더 → 시작 1회, 다시 → 정지"
if ! demo_holds "$D1" "⌃⇧F18"; then
  say "  FAIL  데모가 ⌃⇧F18 을 쥐고 있지 않아 키 입력 검사를 건너뜀"; FAILS=$((FAILS + 1))
elif ! bring_front "$FP" front; then
  say "  FAIL  검사용 앞 창을 맨 앞으로 만들지 못해 키 입력 검사를 건너뜀 (맨 앞: $("$TOOL" frontmost))"; FAILS=$((FAILS + 1))
else
  say "  검사용 앞 창 pid $FP 가 맨 앞"
  "$TOOL" listen 3 $F18 > "$OUT/listen-F18.log" 2>&1 &
  LP=$!; disown "$LP"; PIDS+=("$LP")
  wait_log "$OUT/listen-F18.log" "listen (ready|: 이벤트 탭을 만들지 못함)" 3 || true
  hold_key "$FP" $F18 4 2>>"$LOG" || say "  (키 입력 거부)"
  wait_log "$D1" "세션 running" 5 || true
  sleep 0.4
  check "누른 채 있기: 누름 → 시작 정확히 1회" test "$(count "$D1" "누름 → 시작")" -eq 1
  check "누를 때 마루는 비활성, 맨 앞은 검사용 앞 창" grep -q "누름 → 시작 · 마루 활성=false · 맨 앞=hotkey-tool($FP)" "$D1"
  check "놓음 이벤트를 받음" grep -q "\] 놓음" "$D1"
  check "세션 starting → running" grep -q "세션 running" "$D1"
  check "앞 창은 F18 키를 받지 않음 (단축키가 가져감)" bash -c "! grep -q 'code=$F18' '$OUT/front.log'"
  front_after "누른 뒤에도 맨 앞은 검사용 앞 창"
  if grep -q "listen ready" "$OUT/listen-F18.log"; then
    say "  참고: 이벤트 탭이 본 F18 keyDown $(count "$OUT/listen-F18.log" "keyDown") 개(자동 반복 $(count "$OUT/listen-F18.log" "autorepeat=true") 개), keyUp $(count "$OUT/listen-F18.log" "keyUp") 개 · 데모가 받은 누름 → 시작 $(count "$D1" "누름 → 시작") 개, 놓음 $(count "$D1" "\] 놓음") 개"
  else
    say "  참고: 이 셸에 입력 모니터링 허용이 없어 keyDown 반복 수는 세지 못함 (System Events 로 keyDown 5번을 보냄)"
  fi
  sleep 1.5
  background_tap "$D1" $F18 정지 "⌃⇧F18 한 번" "⌃⇧F18"
fi

say "③ 설정 기록기 (데모를 앞으로): ⌃⇧F19 로 바꿈 → 지금 조합 누름은 '그대로' → ⌘↩ 거절 → esc 취소"
if start_recording "$D1"; then
  check "기록 시작" true
  # 기록할 조합을 누른 채 keyDown 을 더 보냄: 새로 등록된 ⌃⇧F19 로 오는 반복이 통역을 시작하면 안 됨.
  N0=$(count "$D1" "누름 →")
  hold_key "$DEMO" $F19 4 2>>"$LOG" || say "  (키 입력 거부)"
  wait_log "$D1" "바꿈: ⌃⇧F18 → ⌃⇧F19" 3 || true
  sleep 0.5
  check "기록한 조합을 누른 채 있어도 통역은 바뀌지 않음 (누름 → 기록 없음)" test "$(count "$D1" "누름 →")" -eq "$N0"
  check "기록기: '바꿈: ⌃⇧F18 → ⌃⇧F19 (새 조합 등록 뒤 이전 조합 해제)'" grep -q "바꿈: ⌃⇧F18 → ⌃⇧F19 (새 조합 등록 뒤 이전 조합 해제)" "$D1"
  check "이전 조합 ⌃⇧F18 은 해제됨 (다른 프로세스가 독점 등록 가능)" probe_free $F18 $CS
  check "새 조합 ⌃⇧F19 는 데모가 쥐고 있음 (다른 프로세스는 등록 못 함)" bash -c "'$TOOL' probe $F19 $CS | grep -q 'status=-9878'"
  shot "단축키" settings-shortcut-changed.png
  N=$(count "$D1" "누름 →")
  if start_recording "$D1"; then
    tap "$DEMO" $F19 cs 2>>"$LOG" || say "  (키 입력 거부)"
    wait_log "$D1" "기록 중 지금 단축키를 누름: 그대로 ⌃⇧F19" 3 || true
    check "기록 중 지금 조합(⌃⇧F19) 누름: '그대로', 통역은 바뀌지 않음" \
      bash -c "grep -q '기록 중 지금 단축키를 누름: 그대로 ⌃⇧F19' '$D1' && [[ \$(grep -c '누름 →' '$D1') -eq $N ]]"
  else skip "기록 중 지금 조합 누름 (데모를 앞으로 가져오지 못함)"; fi
  if ! probe_free $RET 256; then skip "기록 중 ⌘↩ (다른 프로세스가 ⌘↩ 를 전역 등록해 보내지 않음)"
  elif start_recording "$D1"; then
    S=$(count "$D1" "세션 starting")
    tap "$DEMO" $RET cmd 2>>"$LOG" || say "  (키 입력 거부)"
    wait_log "$D1" "바꾸지 않음: ⌘↩ 마루 안 단축키와 같음" 3 || true
    sleep 0.5
    check "기록 중 ⌘↩: '마루 안 단축키와 같음'으로 거절, 메뉴의 통역 시작으로 가지 않음" \
      bash -c "grep -q '바꾸지 않음: ⌘↩ 마루 안 단축키와 같음 (통역 시작/정지 ⌘↩)' '$D1' && [[ \$(grep -c '세션 starting' '$D1') -eq $S ]]"
    shot "단축키" settings-shortcut-rejected.png
    tap "$DEMO" $ESC none 2>>"$LOG" || say "  (키 입력 거부)"
    wait_log "$D1" "기록 취소 · ⌃⇧F19 계속 사용 중" 3 || true
    check "esc: '기록 취소 · ⌃⇧F19 계속 사용 중'" grep -q "기록 취소 · ⌃⇧F19 계속 사용 중" "$D1"
  else skip "⌘↩ 거절·esc 취소 (데모를 앞으로 가져오지 못함)"; fi
  if ! probe_free $SLASH 768; then skip "기록 중 ⇧⌘/ (다른 프로세스가 전역 등록해 보내지 않음)"
  elif start_recording "$D1"; then
    tap "$DEMO" $SLASH sc 2>>"$LOG" || say "  (키 입력 거부)"
    sleep 0.8
    if grep -q "바꾸지 않음: ⇧⌘/ macOS 키보드 단축키에서 사용 중" "$D1"; then
      check "기록 중 ⇧⌘/(macOS '도움말 메뉴 보기'): 'macOS 키보드 단축키에서 사용 중'으로 거절" true
    else
      say "  참고: ⇧⌘/ 는 기록기까지 오지 않음 (macOS 가 먼저 가져감). 이런 조합은 기록되지 않고 그대로 기록 중으로 남음"
    fi
    tap "$DEMO" $ESC none 2>>"$LOG" || true
    sleep 0.4
    tap "$DEMO" $ESC none 2>>"$LOG" || true
  fi
  # fn(지구본): System Events 로는 fn 을 누를 수 없어 이 데모 프로세스에만 키 이벤트를 넣습니다(postToPid, 기록기 경로만).
  if start_recording "$D1"; then
    .build/ui-demo/ui-keys "$DEMO" ctrl+shift+fn+j >> "$LOG" 2>&1 || say "  (키 입력 실패)"
    wait_log "$D1" "바꾸지 않음: fn⌃⇧J" 3 || true
    check "기록 중 fn⌃⇧J: 'fn(지구본)을 함께 누른 조합은 쓸 수 없음'으로 거절, ⌃⇧F19 계속 사용 중" \
      grep -q "바꾸지 않음: fn⌃⇧J fn(지구본)을 함께 누른 조합은 쓸 수 없음 (fn 없이 누르세요) · ⌃⇧F19 계속 사용 중" "$D1"
    shot "단축키" settings-shortcut-fn-rejected.png
    G=$(count "$D1" "그대로: ⌃⇧F19")
    .build/ui-demo/ui-keys "$DEMO" ctrl+shift+fn+f19 >> "$LOG" 2>&1 || say "  (키 입력 실패)"
    sleep 0.6
    check "기록 중 fn 이 붙은 ⌃⇧F19(기능 키의 fn 은 무시): 받아서 '그대로: ⌃⇧F19'" test "$(count "$D1" "그대로: ⌃⇧F19")" -gt "$G"
  else skip "fn 기록 검사 (데모를 앞으로 가져오지 못함)"; fi
  # ⌃↩: 규칙은 받는 두 키 조합. 이 Mac 처럼 macOS 키보드 단축키에 켜져 있으면 그 이유로, 아니면 검사용 데모 제한으로 거절됨.
  if ! probe_free $RET 4096; then skip "기록 중 ⌃↩ (다른 프로세스가 ⌃↩ 를 전역 등록해 보내지 않음)"
  elif start_recording "$D1"; then
    P=$(count "$D1" "누름 →")
    tap "$DEMO" $RET ctrl 2>>"$LOG" || say "  (키 입력 거부)"
    sleep 0.8
    if grep -Eq "바꾸지 않음: ⌃↩ (macOS 키보드 단축키에서 사용 중|검사용 데모는 F16–F19 만 등록함) · ⌃⇧F19 계속 사용 중" "$D1"; then
      check "기록 중 ⌃↩: 수정 키 규칙은 통과, $(grep -oE '바꾸지 않음: ⌃↩ [^·]*' "$D1" | tail -1 | sed 's/바꾸지 않음: ⌃↩ //')(으)로 거절, ⌃⇧F19 계속 사용 중" true
    else
      check "기록 중 ⌃↩ 가 기록기에 옴" false
    fi
    check "⌃↩ 를 눌러도 통역은 바뀌지 않음" test "$(count "$D1" "누름 →")" -eq "$P"
    check "⌃↩ 는 '수정 키를 두 개 이상' 으로 거절되지 않음" bash -c "! grep -q '바꾸지 않음: ⌃↩ ⌃ 또는 ⌘' '$D1'"
    tap "$DEMO" $ESC none 2>>"$LOG" || true
    sleep 0.4
    grep -q "기록 시작" "$D1" && tail -n 2 "$D1" | grep -q "기록 취소" || tap "$DEMO" $ESC none 2>>"$LOG" || true
  else skip "⌃↩ 기록 검사 (데모를 앞으로 가져오지 못함)"; fi
else
  skip "설정 기록기 (데모를 앞으로 가져오지 못함)"
fi

say "④ 다른 앱이 독점한 ⌃⇧F17 을 기록하려 누름 → 그 앱만 받고 데모는 바꾸지 않음, esc 취소"
hold_proc F17 $F17; H17=$HOLD_PID
if start_recording "$D1"; then
  B=$(count "$D1" "바꿈:")
  tap "$DEMO" $F17 cs 2>>"$LOG" || say "  (키 입력 거부)"
  sleep 0.8
  check "점유 프로세스가 ⌃⇧F17 누름을 받음" grep -q "F17 hotkey pressed" "$OUT/hold-F17.log"
  check "데모는 바꾸지 않음 (그 키는 기록기까지 오지 않음)" test "$(count "$D1" "바꿈:")" -eq "$B"
  tap "$DEMO" $ESC none 2>>"$LOG" || say "  (키 입력 거부)"
  wait_log "$D1" "기록 취소" 3 || true
  check "esc 로 취소, ⌃⇧F19 계속 사용 중" bash -c "tail -n 5 '$D1' | grep -q '기록 취소 · ⌃⇧F19 계속 사용 중'"
else skip "다른 앱이 독점한 조합 기록 (데모를 앞으로 가져오지 못함)"; fi
kill "$H17" 2>/dev/null || true

say "⑤ 다른 프로세스가 ⌃⇧F18 독점 중 '기본값으로' → 실패, 쓰던 ⌃⇧F19 는 그대로 동작"
hold_proc F18b $F18; H18b=$HOLD_PID
ax press "기본값으로 되돌리기"
wait_log "$D1" "바꾸지 않음: ⌃⇧F18 다른 앱이 이미 독점 등록함 · ⌃⇧F19 계속 사용 중" 3 || true
check "기본값으로 실패: '바꾸지 않음: ⌃⇧F18 다른 앱이 이미 독점 등록함 · ⌃⇧F19 계속 사용 중'" \
  grep -q "바꾸지 않음: ⌃⇧F18 다른 앱이 이미 독점 등록함 · ⌃⇧F19 계속 사용 중" "$D1"
shot "단축키" settings-shortcut-reset-failed.png
background_tap "$D1" $F19 시작 "실패한 바꾸기 뒤 ⌃⇧F19" "⌃⇧F19"
sleep 1
background_tap "$D1" $F19 정지 "⌃⇧F19 다시" "⌃⇧F19"

say "⑥ 종료 → ⌃⇧F19 해제, 다시 실행 → 저장된 ⌃⇧F19 등록 (기본값으로 돌아가지 않음)"
check "종료 요청으로 데모가 끝남" quit_demo
check "종료하면서 '종료: 등록 해제'" grep -q "종료: 등록 해제" "$D1"
check "종료 뒤 ⌃⇧F19 비어 있음" probe_free $F19 $CS
D2="$OUT/demo-2.log"
launch_demo "$D2"
check "다시 실행: '등록: ⌃⇧F19' (저장된 조합)" grep -q "\] 등록: ⌃⇧F19" "$D2"

say "⑦ 끄기 → 해제·저장, 다시 실행해도 꺼짐, 켜기 → 다시 등록"
ax press "다른 앱에서도 단축키로 시작/정지"
wait_log "$D2" "꺼짐: 등록 해제" 3 || true
check "끄면 '꺼짐: 등록 해제'" grep -q "꺼짐: 등록 해제" "$D2"
check "끈 뒤 ⌃⇧F19 비어 있음" probe_free $F19 $CS
check "종료" quit_demo
D3="$OUT/demo-3.log"
launch_demo "$D3"
check "다시 실행: 꺼진 채 시작 (등록 없음)" bash -c "grep -q '꺼짐: 등록 해제' '$D3' && ! grep -q '\] 등록: ' '$D3'"
shot "단축키" settings-shortcut-off.png
ax press "다른 앱에서도 단축키로 시작/정지"
wait_log "$D3" "\] 등록: ⌃⇧F19" 3 || true
check "다시 켜면 '등록: ⌃⇧F19'" grep -q "\] 등록: ⌃⇧F19" "$D3"

say "⑧ 점유를 풀고 '기본값으로' → ⌃⇧F18, 다른 앱이 앞일 때 시작/정지"
kill "$H18b" 2>/dev/null || true; sleep 0.3
ax press "기본값으로 되돌리기"
wait_log "$D3" "바꿈: ⌃⇧F19 → ⌃⇧F18" 3 || true
check "기본값으로: '바꿈: ⌃⇧F19 → ⌃⇧F18'" grep -q "바꿈: ⌃⇧F19 → ⌃⇧F18" "$D3"
check "⌃⇧F19 해제됨" probe_free $F19 $CS
background_tap "$D3" $F18 시작 "기본값 ⌃⇧F18" "⌃⇧F18"
sleep 1
background_tap "$D3" $F18 정지 "⌃⇧F18 다시" "⌃⇧F18"

say "⑨ 종료 → 해제"
check "종료" quit_demo
check "종료하면서 '종료: 등록 해제'" grep -q "종료: 등록 해제" "$D3"
check "종료 뒤 ⌃⇧F18 비어 있음" probe_free $F18 $CS

say "⑩ 실제 기본 ⌃⇧↩: 지금 이 Mac 에서 독점 등록이 되는지 한 번 시도하고 곧바로 해제"
if probe_free $RET $CS; then check "⌃⇧↩ 독점 등록 가능 (곧바로 해제)" true
else skip "⌃⇧↩ 는 다른 프로세스가 이미 독점 등록함 (이 기능이 든 실제 마루가 실행 중이면 그 앱). 검사는 이 조합으로 키를 보내지 않음"; REAL_FREE=0; fi

if [[ "${MARU_HOTKEY_REAL_DEFAULT:-0}" == 1 ]]; then
  say "⑪ 처음 실행한 데모가 실제 기본 ⌃⇧↩ 를 등록, 다른 앱이 앞일 때 시작/정지 (별도 저장소를 비우고)"
  defaults delete "$STORE" >/dev/null 2>&1 || true
  D4="$OUT/demo-4-real-default.log"
  launch_demo "$D4" --demo-hotkey-real-default
  if [[ $REAL_FREE == 1 ]]; then
    check "처음 실행: '등록: ⌃⇧↩'" grep -q "\] 등록: ⌃⇧↩" "$D4"
    background_tap "$D4" $RET 시작 "실제 기본 ⌃⇧↩" "⌃⇧↩"
    sleep 1
    background_tap "$D4" $RET 정지 "⌃⇧↩ 다시" "⌃⇧↩"
    check "앞 창은 ⌃⇧↩ 를 받지 않음" bash -c "! grep -q 'code=$RET' '$OUT/front.log'"
    check "종료" quit_demo
    check "종료 뒤 ⌃⇧↩ 비어 있음" probe_free $RET $CS
  else
    # 다른 프로세스(실행 중인 실제 마루 등)가 ⌃⇧↩ 를 쥐고 있음: 데모가 빼앗지 않고 이유를 보이는지만 보고, ⌃⇧↩ 는 보내지 않음.
    check "처음 실행: '등록하지 못함: ⌃⇧↩ 다른 앱이 이미 독점 등록함' (빼앗지 않음, 다른 조합으로 바꾸지 않음)" \
      bash -c "grep -q '등록하지 못함: ⌃⇧↩ 다른 앱이 이미 독점 등록함' '$D4' && ! grep -q '\] 등록: ' '$D4'"
    skip "실제 기본 ⌃⇧↩ 로 시작/정지 (다른 프로세스가 쥐고 있어 키를 보내지 않음)"
    check "종료" quit_demo
  fi
else
  say "⑪ 건너뜀: 실제 기본 ⌃⇧↩ 로 시작/정지하는 단계는 MARU_HOTKEY_REAL_DEFAULT=1 일 때만"
fi

REAL_AFTER=$(real_maru)
check "실제 마루 프로세스는 그대로 (${REAL_AFTER:-없음})" test "$REAL_BEFORE" == "$REAL_AFTER"
check "실제 마루 설정 도메인에 단축키 값이 생기지 않음" \
  bash -c "! defaults read app.maru.Maru 2>/dev/null | grep -Eq 'toggleShortcut'"
for f in "$D1" "${D2:-}" "${D3:-}" "${D4:-}"; do
  [[ -n "$f" && -f "$f" ]] || continue
  say "데모 기록 $(basename "$f"):"; grep "\[hotkey" "$f" | sed 's/^/    /' | tee -a "$LOG" >/dev/null
done
say "앞 창 기록:"; sed 's/^/    /' "$OUT/front.log" 2>/dev/null >> "$LOG" || true
say "결과: 통과 $PASSES 개 · 실패 $FAILS 개 · 건너뜀 $SKIPS 개 · 기록 $OUT"
exit $(( FAILS > 0 ))
