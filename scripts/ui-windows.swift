// 주어진 프로세스의 화면 위 창 목록: "창번호 x y 너비 높이 제목"
// 사용: swift scripts/ui-windows.swift <pid>   (scripts/ui-shots.sh 가 사용)
import CoreGraphics
import Foundation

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
