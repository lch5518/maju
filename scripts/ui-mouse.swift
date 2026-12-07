// 격리 데모 프로세스 하나에만 마우스 이벤트를 보냅니다(CGEvent.postToPid). 실제 커서는 움직이지 않고 다른 앱에는 가지 않습니다.
// 사용: ui-mouse <pid> <창번호> drag <x> <y> <dx> <dy>   누름 → 끌기 12번 → 놓기
//       ui-mouse <pid> <창번호> click|rclick|ctrlclick <x> <y>
//       ui-mouse <pid> <창번호> scroll <x> <y> <줄>     양수는 위로(내용을 아래로) 굴림
//       ui-mouse <pid> <창번호> hover <x> <y>          그 점으로 마우스 이동(이동 8번, 숨은 스크롤 막대를 드러냄)
// 좌표는 CGWindowList 와 같은 화면 왼쪽 위 기준 pt. (scripts/overlay-drag-check.sh 가 사용)
//
// PID 로 보낸 이벤트에는 창 서버가 창 번호와 창 안 좌표를 채워 주지 않아, 그대로 보내면 어떤 뷰에도 닿지 않습니다(실측).
// 그래서 창 번호(NSEvent 로 만든 이벤트의 51번 칸)와 창 안 좌표(비공개 CGEventSetWindowLocation)를 직접 넣습니다.
// 끌기 도중 창이 움직일 수 있어 이벤트마다 창의 현재 위치를 다시 읽습니다.
//
// 안전: 자막 창 끌기는 창 서버가 "실제" 마우스를 따라 옮기는 기본 창 이동입니다. 사용자가 실제 버튼을 누르고 있는 순간
// 합성 누름이 끌기를 시작하면 데모 창이 사용자의 실제 끌기를 가로챕니다(실측: 데모 창이 −201, −175pt 움직이고 앞으로 옴).
// 그래서 누름을 보내기 전에 실제 마우스 버튼이 모두 놓여 있고 실제 입력이 1.5초 이상 없을 때까지 기다리고,
// 20초 안에 그렇지 않으면 아무것도 보내지 않고 끝냅니다(종료 코드 3 = 건너뜀).
import AppKit
import CoreGraphics

let a = CommandLine.arguments
guard a.count >= 6, let pid = pid_t(a[1]), let window = Int(a[2]), let x = Double(a[4]), let y = Double(a[5]) else {
    FileHandle.standardError.write(Data("사용: ui-mouse <pid> <창번호> drag|click|rclick|ctrlclick|scroll <x> <y> …\n".utf8))
    exit(2)
}
let command = a[3]
let extra = a.dropFirst(6).compactMap(Double.init)

let setWindowLocation: (@convention(c) (CGEvent, CGPoint) -> Void)? = {
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") else { return nil }
    return unsafeBitCast(sym, to: (@convention(c) (CGEvent, CGPoint) -> Void).self)
}()

func bounds() -> CGRect? {
    let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window)) as? [[String: Any]]
    guard let b = list?.first?[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
    return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
}

func deliver(_ cg: CGEvent, at p: CGPoint, frame: CGRect) {
    cg.location = p
    setWindowLocation?(cg, CGPoint(x: p.x - frame.minX, y: p.y - frame.minY))
    cg.setIntegerValueField(CGEventField(rawValue: 51)!, value: Int64(window))
    cg.postToPid(pid)
}

func post(_ type: NSEvent.EventType, _ p: CGPoint, flags: NSEvent.ModifierFlags = []) {
    guard let frame = bounds() else { return }
    let local = NSPoint(x: p.x - frame.minX, y: frame.maxY - p.y)
    guard let e = NSEvent.mouseEvent(with: type, location: local, modifierFlags: flags,
                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window,
                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
          let cg = e.cgEvent else { return }
    deliver(cg, at: p, frame: frame)
}

func waitForIdleHardware() {
    let any = CGEventType(rawValue: ~0)!
    let deadline = Date().addingTimeInterval(20)
    while Date() < deadline {
        let down = [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.hidSystemState, button: $0) }
        if !down, CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any) >= 1.5 { return }
        usleep(100_000)
    }
    FileHandle.standardError.write(Data("ui-mouse: 실제 마우스·키 입력이 쉬지 않아 건너뜀\n".utf8))
    exit(3)
}

let p = CGPoint(x: x, y: y)
if command != "hover" { waitForIdleHardware() }
switch command {
case "drag" where extra.count == 2:
    let (dx, dy) = (extra[0], extra[1])
    post(.leftMouseDown, p); usleep(80_000)
    for i in 1...12 {
        let t = Double(i) / 12
        post(.leftMouseDragged, CGPoint(x: x + dx * t, y: y + dy * t)); usleep(25_000)
    }
    usleep(80_000)
    post(.leftMouseUp, CGPoint(x: x + dx, y: y + dy))
case "click", "ctrlclick":
    let flags: NSEvent.ModifierFlags = command == "ctrlclick" ? [.control] : []
    post(.leftMouseDown, p, flags: flags); usleep(80_000); post(.leftMouseUp, p, flags: flags)
case "hover":
    for i in 0..<8 { post(.mouseMoved, CGPoint(x: x - Double(7 - i) * 3, y: y)); usleep(40_000) }
case "rclick":
    post(.rightMouseDown, p); usleep(80_000); post(.rightMouseUp, p)
case "scroll" where extra.count == 1:
    guard let frame = bounds(),
          let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(extra[0] * 12), wheel2: 0, wheel3: 0)
    else { exit(1) }
    deliver(cg, at: p, frame: frame)
default:
    exit(2)
}
