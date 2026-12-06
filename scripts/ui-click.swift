// 격리 데모 프로세스 하나에만 마우스 누름을 보냅니다 (실제 커서는 움직이지 않음). 메뉴·팝오버 검수용.
// 사용: ui-click <pid> <화면 x> <화면 y>   (좌표는 CGWindowList 와 같은 왼쪽 위 기준 pt)
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 4, let pid = pid_t(CommandLine.arguments[1]),
      let x = Double(CommandLine.arguments[2]), let y = Double(CommandLine.arguments[3]) else {
    FileHandle.standardError.write(Data("사용: ui-click <pid> <x> <y> [창번호]\n".utf8))
    exit(2)
}
let window = CommandLine.arguments.count > 4 ? Int64(CommandLine.arguments[4]) : nil
let p = CGPoint(x: x, y: y)
let source = CGEventSource(stateID: .privateState)
for type in [CGEventType.leftMouseDown, .leftMouseUp] {
    let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
    e?.setIntegerValueField(.mouseEventClickState, value: 1)
    if let window {
        e?.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: window)
        e?.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: window)
    }
    e?.postToPid(pid)
    usleep(60_000)
}
