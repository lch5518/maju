// 격리 데모 프로세스 하나의 접근성 트리를 읽거나, 이름으로 찾은 컨트롤을 누릅니다 (VoiceOver 가 보는 이름 검수용).
// 사용: ui-ax <pid> dump [깊이]          창별 접근성 트리 (역할 · 이름 · 값)
//       ui-ax <pid> press <이름>        이름(AXDescription/AXTitle)이 같은 첫 컨트롤에 AXPress (메뉴 버튼은 AXShowMenu)
//       ui-ax <pid> frame <이름>        이름(또는 글자 값)이 같은 첫 요소의 화면 위치 "x y 너비 높이" (왼쪽 위 기준 pt)
//       ui-ax <pid> value <이름>        그 요소의 "값 | 값 설명 | 켜짐/꺼짐" (슬라이더의 VoiceOver 값 검수)
//       ui-ax <pid> set <이름> <숫자>   이름이 같은 첫 요소(슬라이더)의 값을 바꿈
//       <이름> 자리에 role:AXValueIndicator 처럼 쓰면 그 역할의 첫 요소. MAJU_AX_WINDOW=자막 이면 그 제목의 창에서만 찾음.
//       ui-ax <pid> frontmost           데모 앱이 맨 앞(활성)인지 true/false
//       ui-ax <pid> front               데모 앱을 맨 앞으로 (메뉴는 앞에 있는 앱에서만 열린 채 남습니다)
//       ui-ax <pid> close|minimize <창 제목>   그 창의 닫기 단추를 누르거나 최소화 (앱을 활성화하지 않음)
//       ui-ax <pid> move <창 제목> <x> <y>       그 창을 옮김 (화면 왼쪽 위 기준)
//       ui-ax <pid> resize <창 제목> <너비> <높이>  그 창의 크기를 바꿈 (왼쪽 위 고정)
//       ui-ax <pid> hide|unhide          데모 앱 가리기 / 가리기 해제 (AXHidden)
// 다른 앱에는 접근하지 않습니다. (scripts/ui-interact.sh 가 사용)
import ApplicationServices
import Foundation

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func str(_ e: AXUIElement, _ name: String) -> String? {
    guard let v = attr(e, name) else { return nil }
    if let s = v as? String { return s.isEmpty ? nil : s }
    if let n = v as? NSNumber { return n.stringValue }
    return nil
}
func children(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func label(_ e: AXUIElement) -> String {
    [str(e, kAXDescriptionAttribute), str(e, kAXTitleAttribute)].compactMap { $0 }.first ?? ""
}

guard CommandLine.arguments.count >= 3, let pid = pid_t(CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("사용: ui-ax <pid> dump|press …\n".utf8)); exit(2)
}
let app = AXUIElementCreateApplication(pid)
// 응답하지 않는 앱 때문에 멈추지 않도록 짧은 시간 제한.
AXUIElementSetMessagingTimeout(app, 2.0)
let onlyWindow = ProcessInfo.processInfo.environment["MAJU_AX_WINDOW"].flatMap { $0.isEmpty ? nil : $0 }
let windows = ((attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [])
    .filter { w in onlyWindow.map { str(w, kAXTitleAttribute) == $0 } ?? true }

switch CommandLine.arguments[2] {
case "front":
    let r = AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    print("맨 앞으로 → \(r == .success ? "성공" : "실패(\(r.rawValue))")")
case "dump":
    let maxDepth = CommandLine.arguments.count > 3 ? Int(CommandLine.arguments[3]) ?? 12 : 12
    func walk(_ e: AXUIElement, _ depth: Int) {
        let role = str(e, kAXRoleAttribute) ?? "?"
        let name = label(e)
        let value = str(e, kAXValueAttribute).map { " = \($0.prefix(80))" } ?? ""
        let selected = (attr(e, kAXSelectedAttribute) as? Bool) == true ? " [선택됨]" : ""
        let enabled = (attr(e, kAXEnabledAttribute) as? Bool) == false ? " [꺼짐]" : ""
        if !(role == "AXGroup" && name.isEmpty && value.isEmpty) || depth < 2 {
            print(String(repeating: "  ", count: depth) + "\(role) \"\(name)\"\(value)\(selected)\(enabled)")
        }
        guard depth < maxDepth else { return }
        for c in children(e) { walk(c, depth + 1) }
    }
    for w in windows { walk(w, 0) }
case "frontmost":
    print((attr(app, kAXFrontmostAttribute) as? Bool) == true)
case "press", "frame", "set", "value":
    let target = CommandLine.arguments[3]
    // 깊이 제한: 화면이 잠긴 동안 창 목록이 앱 자신을 돌려줘 끝없이 내려가는 것을 실측했습니다 (이때는 찾지 못함으로 끝냄).
    func find(_ e: AXUIElement, _ depth: Int = 0) -> AXUIElement? {
        if target.hasPrefix("role:") ? str(e, kAXRoleAttribute) == String(target.dropFirst(5))
            : (label(e) == target || (CommandLine.arguments[2] == "frame" && str(e, kAXValueAttribute) == target)) { return e }
        guard depth < 40 else { return nil }
        for c in children(e) { if let f = find(c, depth + 1) { return f } }
        return nil
    }
    guard let el = windows.lazy.compactMap({ find($0) }).first else {
        FileHandle.standardError.write(Data("찾지 못함: \(target)\n".utf8)); exit(1)
    }
    if CommandLine.arguments[2] == "value" {
        let enabled = (attr(el, kAXEnabledAttribute) as? Bool) == false ? "꺼짐" : "켜짐"
        print("\(str(el, kAXValueAttribute) ?? "-") | \(str(el, "AXValueDescription") ?? "-") | \(enabled)")
        exit(0)
    }
    if CommandLine.arguments[2] == "set" {
        guard CommandLine.arguments.count > 4, let v = Double(CommandLine.arguments[4]) else { exit(2) }
        let r = AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, NSNumber(value: v))
        print("set \"\(target)\" \(v) → \(r == .success ? "성공" : "실패(\(r.rawValue))") · 값: \(str(el, kAXValueAttribute) ?? "-")")
        exit(r == .success ? 0 : 1)
    }
    if CommandLine.arguments[2] == "frame" {
        var p = CGPoint.zero, sz = CGSize.zero
        if let v = attr(el, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
        if let v = attr(el, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &sz) }
        print(Int(p.x), Int(p.y), Int(sz.width), Int(sz.height))
        exit(0)
    }
    var actions: CFArray?
    AXUIElementCopyActionNames(el, &actions)
    let names = (actions as? [String]) ?? []
    let action = names.contains(kAXShowMenuAction) && !names.contains(kAXPressAction) ? kAXShowMenuAction : kAXPressAction
    let r = AXUIElementPerformAction(el, action as CFString)
    print("\(action) \"\(target)\" → \(r == .success ? "성공" : "실패(\(r.rawValue))") · 동작: \(names.joined(separator: ","))")
case "close", "minimize", "move", "resize":
    guard CommandLine.arguments.count > 3,
          let w = windows.first(where: { str($0, kAXTitleAttribute)?.hasPrefix(CommandLine.arguments[3]) == true }) else {
        FileHandle.standardError.write(Data("창을 찾지 못함\n".utf8)); exit(1)
    }
    let r: AXError
    switch CommandLine.arguments[2] {
    case "close":
        guard let button = attr(w, kAXCloseButtonAttribute) else {
            FileHandle.standardError.write(Data("닫기 단추 없음\n".utf8)); exit(1)
        }
        r = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    case "minimize":
        r = AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    case "resize":
        guard CommandLine.arguments.count > 5, let wd = Double(CommandLine.arguments[4]), let ht = Double(CommandLine.arguments[5]) else { exit(2) }
        var size = CGSize(width: wd, height: ht)
        r = AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    default:
        guard CommandLine.arguments.count > 5, let x = Double(CommandLine.arguments[4]), let y = Double(CommandLine.arguments[5]) else { exit(2) }
        var point = CGPoint(x: x, y: y)
        r = AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &point)!)
    }
    print("\(CommandLine.arguments[2]) \"\(CommandLine.arguments[3])\" → \(r == .success ? "성공" : "실패(\(r.rawValue))")")
    exit(r == .success ? 0 : 1)
case "hide", "unhide":
    let r = AXUIElementSetAttributeValue(app, kAXHiddenAttribute as CFString,
                                         CommandLine.arguments[2] == "hide" ? kCFBooleanTrue : kCFBooleanFalse)
    print("\(CommandLine.arguments[2]) → \(r == .success ? "성공" : "실패(\(r.rawValue))")")
    exit(r == .success ? 0 : 1)
default:
    exit(2)
}
