import Foundation
import CoreText
import CoreGraphics

public struct CaptionCue: Equatable {
    public var lines: [[Int]]      // word indexes per line
    public var start: Int          // frames
    public var end: Int
    public var size: Double
    public var baseline: Double    // y of the first line
}

public struct TextMeter {
    let font: String, style: String
    func ct(_ size: Double) -> CTFont {
        let d = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: font, kCTFontStyleNameAttribute: style] as CFDictionary)
        return CTFontCreateWithFontDescriptor(d, size, nil)
    }
    public init(font: String, style: String) { self.font = font; self.style = style }
    public func width(_ s: String, size: Double) -> Double {
        let a = NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ct(size)])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(a), nil, nil, nil)
    }
    func lineHeight(_ size: Double) -> Double { let f = ct(size); return CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f) }
    func capHeight(_ size: Double) -> Double { CTFontGetCapHeight(ct(size)) }
    /// First baseline that centres `lines` rows on `y`.
    func baseline(center y: Double, lines: Int, size: Double) -> Double {
        y - Double(lines - 1) * lineHeight(size) / 2 + capHeight(size) / 2
    }
}

public enum CaptionPlanner {
    static let outline = 9.0

    public static func plan(_ w: [SpokenWord], settings: ReelSettings, talking: Bool, totalFrames: Int) -> [CaptionCue] {
        guard !w.isEmpty else { return [] }
        let zone = talking ? Zones.text : Zones.bottom
        let m = TextMeter(font: settings.font, style: settings.fontStyle)
        let two = settings.captionStyle == .twoLines
        let wanted = two ? (talking ? 54.0 : 72.0) : 84.0
        let room = zone.width - 2 * outline
        func text(_ r: [Int]) -> String { r.map { display(w, $0, phrase: !two) }.joined(separator: " ") }
        func fits(_ r: [Int], _ size: Double) -> Bool { m.width(text(r), size: size) <= room }

        func split(_ r: [Int], _ size: Double) -> [[Int]]? { // most even break, no word left alone when avoidable
            if fits(r, size) && (r.count < 5 || !two) { return [r] }
            guard two else { return nil }
            var best: (Double, [[Int]])?
            for i in 1..<max(2, r.count) where i < r.count {
                let a = Array(r[..<i]), b = Array(r[i...])
                guard fits(a, size), fits(b, size) else { continue }
                let lone = r.count >= 4 && (a.count == 1 || b.count == 1) ? 1000.0 : 0
                let s = abs(m.width(text(a), size: size) - m.width(text(b), size: size)) + lone
                if best == nil || s < best!.0 { best = (s, [a, b]) }
            }
            return best?.1 ?? (fits(r, size) ? [r] : nil)
        }

        var groups: [[Int]] = [], cur: [Int] = []
        for i in w.indices {
            if !cur.isEmpty {
                let p = w[cur.last!]
                // A single word before a comma ("First, walk...") stays with what follows it.
                let ends = p.text.closes(two || cur.count == 1 ? ".!?…" : ".!?…,;:", before: w[i].text)
                let full = !two && cur.count >= 4
                if ends || full || w[i].start - p.end > (two ? 0.7 : 0.4) || split(cur + [i], wanted) == nil { groups.append(cur); cur = [] }
            }
            cur.append(i)
        }
        groups.append(cur)
        // A lonely word joins its neighbour or borrows a word from it.
        for g in groups.indices.reversed() where g > 0 && groups[g].count == 1 {
            let i = groups[g][0], prev = groups[g - 1]
            let sentenceBreak = w[prev.last!].text.closes(".!?…,;:", before: w[i].text)
            guard !sentenceBreak, w[i].start - w[prev.last!].end < 0.7 else { continue }
            if prev.count < 4 || two, split(prev + [i], wanted) != nil { groups[g - 1] += [i]; groups[g] = [] }
            else if prev.count >= 3 { groups[g].insert(groups[g - 1].removeLast(), at: 0) }
        }
        groups.removeAll { $0.isEmpty }
        // Two-line style: a short tail of a sentence takes words from the caption before it.
        if two {
            for g in groups.indices where g > 0 {
                while groups[g].count < 4, groups[g - 1].count > groups[g].count + 1,
                      !w[groups[g - 1].last!].text.closes(before: w[groups[g][0]].text),
                      split([groups[g - 1].last!] + groups[g], wanted) != nil {
                    groups[g].insert(groups[g - 1].removeLast(), at: 0)
                }
            }
        }

        let fps = Double(Zones.fps)
        var out: [CaptionCue] = []
        for (n, g) in groups.enumerated() {
            var size = wanted, lines = split(g, size)
            while lines == nil && size > 30 { size -= 2; lines = split(g, size) }
            let l = lines ?? [g]
            let start = Int((w[g[0]].start * fps).rounded())
            let next = n + 1 < groups.count ? Int((w[groups[n + 1][0]].start * fps).rounded()) : totalFrames
            let end = min(next, Int((w[g.last!].end * fps).rounded()) + 12, totalFrames)
            guard end > start else { continue }
            out.append(CaptionCue(lines: l, start: start, end: end, size: size, baseline: m.baseline(center: zone.midY, lines: l.count, size: size)))
        }
        return out
    }

    /// Short phrases read cleaner without commas and full stops, except the one in "20. veku".
    static func display(_ w: [SpokenWord], _ i: Int, phrase: Bool) -> String {
        let s = w[i].text
        if s.last == ".", !s.closes(before: i + 1 < w.count ? w[i + 1].text : nil) { return s }
        return phrase ? s.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:…")) : s
    }
}
