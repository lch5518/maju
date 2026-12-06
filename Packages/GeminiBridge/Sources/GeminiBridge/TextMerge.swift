import Foundation

/// Text assembly helpers for streamed transcripts. Comparison ignores case, spacing and punctuation so
/// that a re-transcription after a reconnect can be matched against what is already on screen.
enum TextMerge {
    struct Normalized {
        var chars: [Character] = []
        var indices: [String.Index] = []
        var isEmpty: Bool { chars.isEmpty }
    }

    static func normalized(_ text: String) -> Normalized {
        var result = Normalized()
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character.isLetter || character.isNumber {
                result.chars.append(character.lowercased().first ?? character)
                result.indices.append(index)
            }
            index = text.index(after: index)
        }
        return result
    }

    /// Text after the first `count` normalized characters of `text`.
    static func suffix(of text: String, _ normalized: Normalized, droppingNormalized count: Int) -> String {
        guard count > 0 else { return text }
        guard count <= normalized.indices.count else { return "" }
        return String(text[text.index(after: normalized.indices[count - 1])...])
    }

    /// Appends a streamed chunk. Chunks normally carry their own leading spaces; a chunk that repeats the
    /// whole accumulated text (cumulative style) replaces it instead of duplicating it.
    static func appendChunk(_ accumulated: String, _ chunk: String) -> String {
        if chunk.isEmpty { return accumulated }
        if accumulated.isEmpty { return chunk }
        if chunk.hasPrefix(accumulated) { return chunk }
        if let last = accumulated.last, let first = chunk.first,
           !last.isWhitespace, !first.isWhitespace,
           ".?!,;:…。".contains(last), first.isLetter || first.isNumber {
            return accumulated + " " + chunk
        }
        return accumulated + chunk
    }

    /// Joins two independent fragments with a single space.
    static func join(_ head: String, _ tail: String) -> String {
        let head = head.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        if head.isEmpty { return tail }
        if tail.isEmpty { return head }
        return head + " " + tail
    }

    /// Collapses whitespace for display.
    static func display(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// If `text` starts with `prefix` (normalized), returns what follows; otherwise nil.
    static func remainder(of text: String, afterPrefix prefix: String) -> String? {
        let p = normalized(prefix)
        guard !p.isEmpty else { return text }
        let t = normalized(text)
        guard t.chars.count >= p.chars.count, Array(t.chars[0..<p.chars.count]) == p.chars else { return nil }
        return suffix(of: text, t, droppingNormalized: p.chars.count)
    }

    /// Interim hypotheses may be cumulative for the whole utterance or cover only the unfinalized tail.
    /// Returns the part to show after the committed text.
    static func provisionalTail(_ hypothesis: String, committed: String) -> String {
        let c = normalized(committed)
        if c.isEmpty { return hypothesis }
        if let rest = remainder(of: hypothesis, afterPrefix: committed) { return rest }
        let h = normalized(hypothesis)
        if !h.isEmpty, c.chars.count >= h.chars.count,
           Array(c.chars[(c.chars.count - h.chars.count)...]) == h.chars {
            return "" // stale hypothesis already covered by committed text
        }
        return hypothesis
    }

    /// Combines text shown before a reconnect (`base`) with the re-transcription produced by the new
    /// connection (`fresh`) without duplicating the overlap that was re-sent.
    static func compose(base: String, fresh: String) -> String {
        let nb = normalized(base)
        let nf = normalized(fresh)
        if nb.isEmpty { return fresh }
        if nf.isEmpty { return base }
        // Fresh re-covers everything shown before (resent audio began at or before the utterance).
        if nf.chars.count >= nb.chars.count, Array(nf.chars[0..<nb.chars.count]) == nb.chars { return fresh }
        // Fresh is still catching up with what was already shown.
        if nb.chars.count >= nf.chars.count, Array(nb.chars[0..<nf.chars.count]) == nf.chars { return base }
        // Fresh contains the whole base after some replayed leading audio: drop the replayed lead-in.
        if let start = firstRange(of: nb.chars, in: nf.chars) {
            return String(fresh[nf.indices[start]...])
        }
        // Fresh contained inside base: nothing new yet.
        if firstRange(of: nf.chars, in: nb.chars) != nil { return base }
        // Overlap: tail of base equals head of fresh.
        let maxOverlap = min(nb.chars.count, nf.chars.count)
        if maxOverlap >= 3 {
            for k in stride(from: maxOverlap, through: 3, by: -1)
            where Array(nb.chars[(nb.chars.count - k)...]) == Array(nf.chars[0..<k]) {
                return join(base, suffix(of: fresh, nf, droppingNormalized: k))
            }
        }
        return join(base, fresh)
    }

    static func firstRange(of needle: [Character], in haystack: [Character]) -> Int? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        for start in 0...(haystack.count - needle.count)
        where haystack[start] == needle[0] && Array(haystack[start..<(start + needle.count)]) == needle {
            return start
        }
        return nil
    }

    /// True when `fragment` (normalized) equals or is contained in `text`.
    static func isContained(_ fragment: String, in text: String) -> Bool {
        let f = normalized(fragment)
        guard !f.isEmpty else { return false }
        return firstRange(of: f.chars, in: normalized(text).chars) != nil
    }

    /// Keeps at most `limit` characters, dropping the oldest text.
    static func capped(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.suffix(limit))
    }
}
