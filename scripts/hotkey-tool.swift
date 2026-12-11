// 전역 단축키 OS 수준 검사 도구 (scripts/hotkey-check.sh 가 사용). 검사 전용 조합만 다룹니다.
// 사용:
//   hotkey-tool hold <이름> <키 코드> <Carbon 수정 키>   그 조합을 Carbon 으로 독점 등록하고 받은 누름/놓음을 기록 (끝낼 때까지 유지)
//   hotkey-tool probe <키 코드> <Carbon 수정 키>         독점 등록이 되는지 한 번 시도하고 곧바로 해제 (status=0 이면 비어 있음)
//   hotkey-tool front                                  검사용 앞 창을 띄워 활성화하고, 받은 키 입력과 활성 상태 변화를 기록
//   hotkey-tool quit <pid>                             그 프로세스 하나에만 종료 요청(Apple 이벤트, applicationWillTerminate 가 불림)
//   hotkey-tool frontmost                              지금 맨 앞 앱의 pid
//   hotkey-tool listen <초> <키 코드>                   듣기 전용 세션 이벤트 탭으로 그 키의 keyDown(자동 반복 표시)/keyUp 을 기록
//                                                     (검사 도구에만 쓰며, 이 셸을 띄운 앱의 입력 모니터링 허용이 필요. 마주는 쓰지 않음)
// 다른 앱에 키를 보내거나 다른 앱의 단축키를 바꾸지 않습니다.
import AppKit
import Carbon.HIToolbox

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
let start = Date()
func say(_ s: String) { print(String(format: "[%7.3f] ", Date().timeIntervalSince(start)) + s) }

final class FrontDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    func applicationDidFinishLaunching(_ n: Notification) {
        let w = NSWindow(contentRect: NSRect(x: 160, y: 160, width: 480, height: 120),
                         styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "마주 단축키 검사 (앞 창)"
        let label = NSTextField(labelWithString: "검사 중입니다. 잠시 뒤 저절로 닫힙니다. 키를 누르지 마세요.")
        label.frame = NSRect(x: 20, y: 46, width: 440, height: 24)
        w.contentView?.addSubview(label)
        w.makeKeyAndOrderFront(nil)
        window = w
        // 받은 키는 기록만 하고 삼킵니다 (검사 중 실수로 누른 키가 어디에도 닿지 않도록).
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
            say("front \(e.type == .keyDown ? "keyDown" : "keyUp") code=\(e.keyCode) repeat=\(e.type == .keyDown && e.isARepeat)")
            return nil
        }
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in say("front active") }
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            say("front resigned active (맨 앞=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"))")
        }
        NSApp.activate(ignoringOtherApps: true)
        say("front pid=\(getpid())")
    }
}

final class HoldDelegate: NSObject, NSApplicationDelegate {
    let name: String
    let key: UInt32
    let mods: UInt32
    var ref: EventHotKeyRef?
    init(name: String, key: UInt32, mods: UInt32) { self.name = name; self.key = key; self.mods = mods }
    func applicationDidFinishLaunching(_ n: Notification) {
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            say("\(CommandLine.arguments[2]) hotkey \(GetEventKind(event) == UInt32(kEventHotKeyPressed) ? "pressed" : "released")")
            return noErr
        }, 2, &types, nil, nil)
        let status = RegisterEventHotKey(key, mods, EventHotKeyID(signature: 0x4D4B_5445, id: 1), // 'MKTE'
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        say("\(name) register keycode=\(key) mods=\(mods) exclusive status=\(status)")
    }
}

switch args.count > 1 ? args[1] : "" {
case "hold" where args.count == 5:
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory) // Dock 아이콘 없음, 포커스를 가져가지 않음
    let d = HoldDelegate(name: args[2], key: UInt32(args[3])!, mods: UInt32(args[4])!)
    app.delegate = d
    app.run()
case "probe" where args.count == 4:
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(UInt32(args[2])!, UInt32(args[3])!, EventHotKeyID(signature: 0x4D4B_5445, id: 2),
                                     GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
    if let ref { UnregisterEventHotKey(ref) }
    print("probe keycode=\(args[2]) mods=\(args[3]) exclusive status=\(status) (곧바로 해제)")
case "front":
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let d = FrontDelegate()
    app.delegate = d
    app.run()
case "quit" where args.count == 3:
    guard let pid = pid_t(args[2]), let app = NSRunningApplication(processIdentifier: pid) else { exit(1) }
    print(app.terminate() ? "종료 요청 보냄: \(app.bundleIdentifier ?? "?") (\(pid))" : "종료 요청 실패")
case "frontmost":
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)
case "listen" where args.count == 4:
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                      eventsOfInterest: mask, callback: { _, type, e, _ in
        if e.getIntegerValueField(.keyboardEventKeycode) == Int64(CommandLine.arguments[3])! {
            let rep = e.getIntegerValueField(.keyboardEventAutorepeat) != 0
            say("listen \(type == .keyDown ? "keyDown" : "keyUp") autorepeat=\(rep)")
        }
        return Unmanaged.passUnretained(e)
    }, userInfo: nil) else { say("listen: 이벤트 탭을 만들지 못함 (터미널 권한)"); exit(1) }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    say("listen ready")
    DispatchQueue.main.asyncAfter(deadline: .now() + Double(args[2])!) { exit(0) }
    CFRunLoopRun()
default:
    FileHandle.standardError.write(Data("사용: hotkey-tool hold <이름> <키 코드> <수정 키> | probe <키 코드> <수정 키> | front | quit <pid> | frontmost | listen <초> <키 코드>\n".utf8))
    exit(2)
}
