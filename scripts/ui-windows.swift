// 주어진 프로세스의 화면 위 창 목록: "창번호 x y 너비 높이 제목"
// 사용: swift scripts/ui-windows.swift <pid>   (scripts/ui-shots.sh 가 사용)
//       ui-windows screens   화면마다 "전체 x y 너비 높이 보이는영역 x y 너비 높이" (주 화면 먼저, 왼쪽 위 기준 pt)
import AppKit
import CoreGraphics
import Foundation

if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "screens" {
    let h = NSScreen.screens.first?.frame.height ?? 0
    func top(_ r: CGRect) -> String { "\(Int(r.minX)) \(Int(h - r.maxY)) \(Int(r.width)) \(Int(r.height))" }
    for s in NSScreen.screens { print(top(s.frame), top(s.visibleFrame)) }
    exit(0)
}

guard CommandLine.arguments.count > 1, let pid = Int32(CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("사용: ui-windows <pid>\n".utf8))
    exit(2)
}
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid && (w[kCGWindowLayer as String] as? Int) != 25 {
    let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
    let name = w[kCGWindowName as String] as? String ?? "-"
    print(w[kCGWindowNumber as String] ?? 0, Int(b["X"] ?? 0), Int(b["Y"] ?? 0), Int(b["Width"] ?? 0), Int(b["Height"] ?? 0), name)
}
