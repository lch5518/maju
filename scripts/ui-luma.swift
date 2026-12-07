// 자막 창 유리 바탕·글자 밝기 검수용 (scripts/overlay-drag-check.sh 가 사용).
// 사용: ui-luma <png> <x> <y> <너비> <높이> [기준 너비]   사각 영역의 WCAG 상대 휘도 "max=… median=…"
//         좌표는 pt. 기준 너비(찍은 영역의 pt 너비)를 주면 픽셀 배율을 맞춥니다.
//       ui-luma diff <a.png> <b.png>                    색이 다른 픽셀 수 (다른 창이 바뀌지 않았는지)
import CoreGraphics
import Foundation
import ImageIO

func pixels(_ path: String) -> (width: Int, height: Int, rgba: [UInt8])? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let ctx = CGContext(data: &buf, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return (image.width, image.height, buf)
}

let a = CommandLine.arguments
if a.count == 4, a[1] == "diff" {
    guard let p = pixels(a[2]), let q = pixels(a[3]), p.width == q.width, p.height == q.height else { print("크기 다름"); exit(1) }
    print(stride(from: 0, to: p.rgba.count, by: 4).filter { i in (0..<3).contains { abs(Int(p.rgba[i + $0]) - Int(q.rgba[i + $0])) > 2 } }.count)
    exit(0)
}
guard a.count >= 6, let img = pixels(a[1]),
      let x = Double(a[2]), let y = Double(a[3]), let w = Double(a[4]), let h = Double(a[5]) else {
    FileHandle.standardError.write(Data("사용: ui-luma <png> <x> <y> <너비> <높이> [기준 너비] | diff <a.png> <b.png>\n".utf8)); exit(2)
}
let scale = a.count > 6 ? Double(img.width) / (Double(a[6]) ?? Double(img.width)) : 1
func lin(_ v: UInt8) -> Double { let c = Double(v) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
var values: [Double] = []
for py in Int(y * scale)..<min(img.height, Int((y + h) * scale)) {
    for px in Int(x * scale)..<min(img.width, Int((x + w) * scale)) {
        let i = (py * img.width + px) * 4
        values.append(0.2126 * lin(img.rgba[i]) + 0.7152 * lin(img.rgba[i + 1]) + 0.0722 * lin(img.rgba[i + 2]))
    }
}
guard !values.isEmpty else { exit(1) }
values.sort()
print(String(format: "max=%.3f median=%.3f", values.last!, values[values.count / 2]))
