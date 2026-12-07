// 격리 데모 프로세스 하나에만 키 입력을 보냅니다 (다른 앱에는 보내지 않음). 키보드 접근 검수용.
// 사용: ui-keys <pid> <키>…   키: cmd+return, cmd+q, cmd+1, cmd+2, cmd+3, cmd+shift+k, cmd+down, tab, shift+tab, space, cmd+comma, escape,
//       ctrl+shift+fn+j, ctrl+shift+fn+f19 (fn 은 지구본 키 표시: scripts/hotkey-check.sh 의 기록기 검사)
//       키 뒤 *N 은 누른 채 자동 반복 keyDown N 개를 더 보냄 (예: cmd+return*3)
// 예) ui-keys 1234 cmd+3 cmd+return     (scripts/ui-interact.sh 가 사용)
import CoreGraphics
import Foundation

let codes: [String: CGKeyCode] = [
    "return": 36, "1": 18, "2": 19, "3": 20, "k": 40, "down": 125, "up": 126, "tab": 48, "space": 49,
    "comma": 43, "escape": 53, "equal": 24, "minus": 27, "0": 29,
    "j": 38, "q": 12, "f16": 106, "f17": 64, "f18": 79, "f19": 80,
]

guard CommandLine.arguments.count > 2, let pid = pid_t(CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("사용: ui-keys <pid> <키>…\n".utf8))
    exit(2)
}
let source = CGEventSource(stateID: .privateState)
for argument in CommandLine.arguments.dropFirst(2) {
    let parts = argument.split(separator: "*")
    let combo = String(parts[0])
    let repeats = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
    var flags: CGEventFlags = []
    var key: CGKeyCode?
    for part in combo.lowercased().split(separator: "+") {
        switch part {
        case "cmd": flags.insert(.maskCommand)
        case "shift": flags.insert(.maskShift)
        case "opt", "alt": flags.insert(.maskAlternate)
        case "ctrl": flags.insert(.maskControl)
        case "fn": flags.insert(.maskSecondaryFn)
        default: key = codes[String(part)]
        }
    }
    guard let key else { FileHandle.standardError.write(Data("알 수 없는 키: \(combo)\n".utf8)); exit(2) }
    for (n, down) in ([true] + Array(repeating: true, count: repeats) + [false]).enumerated() {
        let e = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
        e?.flags = flags
        if down, n > 0 { e?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        e?.postToPid(pid)
        usleep(n > 0 && down ? 60_000 : 30_000)
    }
    usleep(400_000)
}
