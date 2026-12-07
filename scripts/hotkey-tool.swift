// 전역 단축키 OS 수준 검사 도구 (scripts/hotkey-check.sh 가 사용). 검사 전용 조합(⌃⌥⇧⌘ + 키 코드)만 다룹니다.
// 사용:
//   hotkey-tool hold <이름> <키 코드>   ⌃⌥⇧⌘+키를 Carbon 으로 독점 등록하고 받은 누름/놓음을 기록 (끝낼 때까지 유지)
//   hotkey-tool front                 검사용 앞 창을 띄워 활성화하고, 받은 키 입력과 활성 상태 변화를 기록
//   hotkey-tool quit <pid>            그 프로세스 하나에만 종료 요청(Apple 이벤트, applicationWillTerminate 가 불림)
//   hotkey-tool frontmost             지금 맨 앞 앱의 pid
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
        let w = NSWindow(contentRect: NSRect(x: 160, y: 160, width: 460, height: 120),
                         styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "마루 단축키 검사 (앞 창)"
        let label = NSTextField(labelWithString: "검사 중입니다. 몇 초 뒤 저절로 닫힙니다. 키를 누르지 마세요.")
        label.frame = NSRect(x: 20, y: 46, width: 420, height: 24)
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
    var ref: EventHotKeyRef?
    init(name: String, key: UInt32) { self.name = name; self.key = key }
    func applicationDidFinishLaunching(_ n: Notification) {
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            say("\(CommandLine.arguments[2]) hotkey \(GetEventKind(event) == UInt32(kEventHotKeyPressed) ? "pressed" : "released")")
            return noErr
        }, 2, &types, nil, nil)
        let status = RegisterEventHotKey(key, UInt32(controlKey | optionKey | shiftKey | cmdKey),
                                         EventHotKeyID(signature: 0x4D4B_5445, id: 1), // 'MKTE'
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        say("\(name) register keycode=\(key) exclusive status=\(status)")
    }
}

switch args.count > 1 ? args[1] : "" {
case "hold" where args.count == 4:
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory) // Dock 아이콘 없음, 포커스를 가져가지 않음
    let d = HoldDelegate(name: args[2], key: UInt32(args[3])!)
    app.delegate = d
    app.run()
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
default:
    FileHandle.standardError.write(Data("사용: hotkey-tool hold <이름> <키 코드> | front | quit <pid> | frontmost\n".utf8))
    exit(2)
}
