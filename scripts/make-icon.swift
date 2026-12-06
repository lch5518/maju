// 앱 아이콘을 코드로 그려 .iconset 을 만듭니다 (결정적, 외부 자원 없음).
// 사용: swift scripts/make-icon.swift <출력.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset")
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.09
    let tile = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let path = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
    NSGradient(starting: NSColor(srgbRed: 0.07, green: 0.55, blue: 0.53, alpha: 1),
               ending: NSColor(srgbRed: 0.02, green: 0.30, blue: 0.33, alpha: 1))!.draw(in: path, angle: -90)

    // 마주 보는 두 말풍선
    func bubble(_ r: NSRect, tailLeft: Bool, color: NSColor) {
        let b = NSBezierPath(roundedRect: r, xRadius: r.height * 0.32, yRadius: r.height * 0.32)
        let t = NSBezierPath()
        let y = r.minY + r.height * 0.05
        if tailLeft {
            t.move(to: NSPoint(x: r.minX + r.width * 0.16, y: y + r.height * 0.2))
            t.line(to: NSPoint(x: r.minX + r.width * 0.02, y: r.minY - r.height * 0.22))
            t.line(to: NSPoint(x: r.minX + r.width * 0.36, y: y + r.height * 0.1))
        } else {
            t.move(to: NSPoint(x: r.maxX - r.width * 0.16, y: y + r.height * 0.2))
            t.line(to: NSPoint(x: r.maxX - r.width * 0.02, y: r.minY - r.height * 0.22))
            t.line(to: NSPoint(x: r.maxX - r.width * 0.36, y: y + r.height * 0.1))
        }
        t.close()
        color.setFill()
        b.fill()
        t.fill()
    }
    let w = tile.width
    bubble(NSRect(x: tile.minX + w * 0.10, y: tile.minY + w * 0.46, width: w * 0.56, height: w * 0.34),
           tailLeft: true, color: NSColor(white: 1, alpha: 0.96))
    bubble(NSRect(x: tile.minX + w * 0.34, y: tile.minY + w * 0.16, width: w * 0.56, height: w * 0.34),
           tailLeft: false, color: NSColor(srgbRed: 1.0, green: 0.78, blue: 0.36, alpha: 1))

    func label(_ text: String, in r: NSRect, color: NSColor) {
        let font = NSFont.systemFont(ofSize: r.height * 0.5, weight: .heavy)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
    }
    label("EN", in: NSRect(x: tile.minX + w * 0.10, y: tile.minY + w * 0.46, width: w * 0.56, height: w * 0.34),
          color: NSColor(srgbRed: 0.03, green: 0.36, blue: 0.38, alpha: 1))
    label("한", in: NSRect(x: tile.minX + w * 0.34, y: tile.minY + w * 0.16, width: w * 0.56, height: w * 0.34),
          color: NSColor(srgbRed: 0.35, green: 0.18, blue: 0.0, alpha: 1))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appending(path: "icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appending(path: "icon_\(base)x\(base)@2x.png"))
}
print("아이콘 생성: \(out.path)")
