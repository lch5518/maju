#!/usr/bin/env bash
# 격리 데모(scripts/ui-demo.sh)를 장면별로 띄워 그 프로세스의 창만 screencapture -l 로 찍습니다.
# 사용자 앱이나 다른 창은 건드리지 않고, 키 입력·클릭을 보내지 않습니다. 장면마다 데모 프로세스를 끝냅니다.
# 사용: scripts/ui-shots.sh <출력 폴더> [장면 이름…]
#   MAJU_DEMO_FROM=dist/Maju.app 이면 패키지한 릴리스 바이너리로 찍습니다(문서 스크린샷은 이것으로 찍음).
#   --demo-backdrop 장면(자막 창)은 데모가 띄운 배경 창과 자막 창을 실제 화면 위치 그대로 겹쳐 찍습니다
#   (scripts/ui-capture.swift: ScreenCaptureKit 으로 데모 프로세스의 창만 포함. 다른 앱 창·바탕 화면은 들어가지 않음).
#   자막 창은 실제로도 보통 비활성 창이라 이 장면은 데모를 앞으로 가져오지 않습니다(사용자 앱의 포커스를 빼앗지 않음).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:?출력 폴더}
shift || true
mkdir -p "$OUT" .build/ui-demo
swiftc -O -o .build/ui-demo/ui-windows scripts/ui-windows.swift 2>/dev/null
swiftc -O -o .build/ui-demo/ui-ax scripts/ui-ax.swift 2>/dev/null
swiftc -O -o .build/ui-demo/ui-capture scripts/ui-capture.swift 2>/dev/null
MAJU_DEMO_PREPARE_ONLY=1 scripts/ui-demo.sh

# 이름|기다릴 초|인자
SCENES=(
  "main-light|4|--demo-appearance=light --demo-size=980x720"
  "main-dark-scope2|4|--demo-appearance=dark --demo-size=980x720 --demo-scope=2 --demo-direction=en-ko"
  "narrow-light-scope2|4|--demo-appearance=light --demo-size=520x760 --demo-scope=2"
  "narrow-dark-running|12|--demo-appearance=dark --demo-size=560x780 --demo-scope=4 --demo-running"
  "wide-light-running|12|--demo-appearance=light --demo-size=1320x760 --demo-scope=3 --demo-running"
  "scrolled-up-running|12|--demo-appearance=light --demo-size=760x440 --demo-running --demo-scrolled-up"
  "overlay-large-narrow|9|--demo-appearance=dark --demo-overlay --demo-backdrop --demo-overlay-size=560x230 --demo-overlay-scale=1.5 --demo-running --demo-size=760x560"
  "overlay-default|5|--demo-appearance=light --demo-overlay --demo-backdrop --demo-size=760x560"
  "overlay-previous-large|6|--demo-appearance=light --demo-overlay --demo-backdrop --demo-overlay-size=560x230 --demo-overlay-scale=1.5 --demo-size=760x560"
  "overlay-tall-light|6|--demo-appearance=light --demo-overlay --demo-backdrop --demo-correction-last --demo-overlay-size=820x420 --demo-size=760x560"
  "overlay-rapid-turns|6|--demo-appearance=light --demo-overlay --demo-backdrop --demo-rapid-turns --demo-size=760x560"
  "overlay-late-turns|6|--demo-appearance=light --demo-overlay --demo-backdrop --demo-late-turns --demo-size=760x560"
  "overlay-rapid-narrow|6|--demo-appearance=dark --demo-overlay --demo-backdrop --demo-rapid-turns --demo-overlay-size=460x180 --demo-overlay-scale=1.2 --demo-size=760x560"
  "overlay-clear-light|7|--demo-appearance=light --demo-overlay --demo-backdrop --demo-running --demo-size=760x560"
  "overlay-clear-dark|5|--demo-appearance=dark --demo-overlay --demo-backdrop --demo-size=760x560"
  "overlay-clear-contrast|7|--demo-appearance=light --demo-overlay --demo-backdrop --demo-increase-contrast --demo-running --demo-size=760x560"
  "overlay-glass-reduced|6|--demo-appearance=light --demo-overlay --demo-backdrop --demo-reduce-transparency --demo-size=760x560"
  "menu-light|4|--demo-appearance=light --demo-menu --demo-scope=2 --demo-size=760x560"
  "menu-dark|4|--demo-appearance=dark --demo-menu --demo-scope=3 --demo-size=760x560"
  "notices-light|4|--demo-appearance=light --demo-size=980x720 --demo-missing=model,packs --demo-error=마이크_입력이_끊겼습니다._장치를_확인한_뒤_다시_시작하세요."
  "empty-dark|4|--demo-appearance=dark --demo-size=980x720 --demo-empty"
  "settings-light|5|--demo-appearance=light --demo-settings --demo-scope=2 --demo-size=760x560"
  "settings-dark-privacy|5|--demo-appearance=dark --demo-settings --demo-settings-tab=privacy --demo-scope=2 --demo-size=760x560"
  "settings-light-models|5|--demo-appearance=light --demo-settings --demo-settings-tab=models --demo-missing=model --demo-size=760x560"
  "settings-light-shortcut|5|--demo-appearance=light --demo-settings --demo-settings-tab=shortcut --demo-size=760x560"
  "empty-light-compact|4|--demo-appearance=light --demo-size=520x560 --demo-empty"
  "reduced-transparency-light|5|--demo-appearance=light --demo-size=980x720 --demo-reduce-transparency --demo-missing=packs"
)

slug() { echo "$1" | tr ' /()' '----' | tr -s '-'; }

for scene in "${SCENES[@]}"; do
  IFS='|' read -r name wait args <<<"$scene"
  if [[ $# -gt 0 ]] && [[ ! " $* " == *" $name "* ]]; then continue; fi
  # 인자 안의 '_' 는 공백으로 바꿔 넘깁니다 (오류 문구용).
  read -r -a argv <<<"$args"
  for i in "${!argv[@]}"; do argv[$i]=${argv[$i]//_/ }; done
  # --demo-activate: 데모를 앞으로 가져와 창을 활성 상태(실제 사용 모양)로 찍습니다. 장면이 끝나면 데모를 끝냅니다.
  # 자막 창 장면(--demo-backdrop)은 활성화하지 않습니다.
  activate=(--demo-activate)
  [[ "$args" == *--demo-backdrop* ]] && activate=()
  lang_args=()
  [[ -n "${MAJU_DEMO_LANG:-}" ]] && lang_args=(--demo-lang="$MAJU_DEMO_LANG")
  MAJU_DEMO_REUSE=1 scripts/ui-demo.sh ${activate[@]+"${activate[@]}"} ${lang_args[@]+"${lang_args[@]}"} "${argv[@]}" >/dev/null 2>&1 &
  pid=$!
  sleep "$wait"
  if [[ ${#activate[@]} -gt 0 ]]; then
    # 활성화 요청이 거절되는 경우가 있어 접근성으로 데모를 맨 앞으로 한 번 더 가져옵니다(데모 프로세스만).
    ( .build/ui-demo/ui-ax "$pid" front >/dev/null 2>&1 & axp=$!; sleep 3; kill "$axp" 2>/dev/null ) || true
    sleep 0.5
  fi
  while read -r wid x y w h title; do
    [[ -z "$wid" ]] && continue
    file="$OUT/$name--$(slug "$title").png"
    if [[ "$args" == *--demo-backdrop* && ( "$title" == "자막" || "$title" == "Captions" ) ]]; then
      # 유리 검수: 자막 창과 그 뒤 데모 배경 창만 실제 위치 그대로 겹쳐 찍습니다(다른 앱·바탕 화면 제외).
      .build/ui-demo/ui-capture "$pid" "$((x - 40))" "$((y - 32))" "$((w + 80))" "$((h + 64))" "$file"
    elif [[ "$args" == *--demo-backdrop* && ( "$title" == "-" || "$title" == "" ) ]]; then
      continue   # 배경 창 자체는 찍지 않음
    else
      screencapture -x -o -l "$wid" "$file"
    fi
    echo "$file (${w}x${h})"
  done < <(.build/ui-demo/ui-windows "$pid")
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
done
defaults delete app.maju.Maju.uidemo >/dev/null 2>&1 || true
