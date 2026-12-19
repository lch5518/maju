#!/usr/bin/env bash
# Run against a disposable, already-running --ui-demo --demo-lang=ko --demo-menu --demo-overlay --demo-settings-tab=models.
# Usage: bash scripts/settings-focus-check.sh <demo-pid>
set -euo pipefail
cd "$(dirname "$0")/.."
pid=${1:?pass the isolated demo PID}
[[ "$pid" =~ ^[0-9]+$ ]]
osascript -l JavaScript - "$pid" <<'JS'
function run([pid]) {
    const p = Application('System Events').processes.whose({unixId: Number(pid)})[0]
    if (p.bundleIdentifier() !== 'app.maju.Maju.uidemo') throw Error('Isolated Maju demo required')
    const items = p.menuBars[0].menuBarItems[1].menus[0].menuItems.name()
    if (items.filter(x => x === '설정…' || x === 'Settings…').length !== 1) throw Error('Expected one Settings command')
}
JS
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
for tool in ui-ax ui-windows ui-keys; do swiftc -O "scripts/$tool.swift" -o "$scratch/$tool"; done
ax() { "$scratch/ui-ax" "$pid" "$@"; }
settings_id() {
    "$scratch/ui-windows" "$pid" | LC_ALL=C awk '$6=="로컬" && $7=="모델" { print $1 }'
}
expect_front() {
    # ui-windows reads Window Server front-to-back, including the floating caption window.
    local top
    for _ in {1..30}; do
        top=$("$scratch/ui-windows" "$pid" | head -n 1)
        if [[ $(ax frontmost) == true && "$top" == *" 로컬 모델" ]]; then
            local focus
            focus=$(osascript -l JavaScript - "$pid" <<'JS'
function run([pid]) {
    const p = Application('System Events').processes.whose({unixId: Number(pid)})[0]
    try { return p.attributes.byName('AXFocusedWindow').value().name() } catch (_) { return '' }
}
JS
            )
            [[ "$focus" == "로컬 모델" ]] && return 0
        fi
        sleep 0.1
    done
    echo "Settings did not reach the front" >&2
    return 1
}
from_panel() { MAJU_AX_WINDOW="메뉴 막대 창 (데모 미리보기)" ax press "설정…"; }
away() {
    osascript -e 'tell application "Finder" to activate'
    for _ in {1..20}; do [[ $(ax frontmost) == false ]] && return 0; sleep 0.1; done
    return 1
}
away
from_panel
expect_front
first=$(settings_id)
[[ "$first" =~ ^[0-9]+$ ]]
away
from_panel
expect_front
[[ $(settings_id) == "$first" ]]
ax close "Maju"
ax hide
from_panel
expect_front
[[ $(settings_id) == "$first" ]]
[[ $("$scratch/ui-windows" "$pid") != *" Maju"* ]]
ax close "로컬 모델"
[[ -z $(settings_id) ]]
"$scratch/ui-keys" "$pid" cmd+comma
expect_front
echo "PASS: first open, same window after switching apps, hidden with main closed, and Command-comma"
