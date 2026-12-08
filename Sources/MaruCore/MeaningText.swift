import Foundation

/// 뜻을 바꾸지 않는 차이(대소문자, 문장부호, 공백, 천 단위 쉼표)는 지우고, 뜻을 바꾸는 숫자 문장부호는 남긴 비교용 문자열.
///
/// 남기는 것: 숫자 사이의 `.` `:` `/` `-` (1.5, 10:30, 3/4, 3-5), 숫자 앞의 부호 `-` `+` (−15, +3), 숫자 뒤의 `%`,
/// 숫자 앞의 통화 기호, 물음표(질문/서술). 지우는 것: 그 밖의 문장부호, 천 단위 쉼표(12,000 = 12000), 공백.
/// 그래서 "1.5" ≠ "15", "-15" ≠ "15", "15." = "15", "안녕하세요." = "안녕하세요" 입니다.
public enum MeaningText {
    public static func core(_ text: String) -> String {
        let chars = Array(text.lowercased())
        var out = ""
        out.reserveCapacity(chars.count)
        for (i, ch) in chars.enumerated() {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
                continue
            }
            let prev: Character? = i > 0 ? chars[i - 1] : nil
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            let prevDigit = prev?.isNumber == true
            let nextDigit = next?.isNumber == true
            switch ch {
            case ",", "，":
                // 숫자 사이의 쉼표: 뒤에 정확히 세 자리가 이어지면 천 단위(지움), 아니면 소수점 쉼표(남김).
                if prevDigit, nextDigit, !isThousandsSeparator(chars, at: i) { out.append(",") }
            case ".", ":", "/":
                if nextDigit, prevDigit || ch == "." && !(prev?.isLetter ?? false) { out.append(ch) }
            case "-", "−", "–", "‒":
                if nextDigit, prevDigit || !(prev?.isLetter ?? false) { out.append("-") }
            case "+", "±":
                if nextDigit { out.append(ch) }
            case "%", "‰":
                if prevDigit { out.append(ch) }
            case "$", "€", "£", "₩", "¥":
                if nextDigit { out.append(ch) }
            case "?", "？":
                out.append("?")
            default:
                break
            }
        }
        return out
    }

    /// 뜻이 다른지 (문장부호·공백만 바뀐 것은 같음, 숫자 문장부호가 바뀐 것은 다름).
    public static func differs(_ a: String, _ b: String) -> Bool { core(a) != core(b) }

    private static func isThousandsSeparator(_ chars: [Character], at i: Int) -> Bool {
        var j = i + 1
        var digits = 0
        while j < chars.count, chars[j].isNumber { digits += 1; j += 1 }
        return digits == 3
    }
}
