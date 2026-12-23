import Foundation

public struct SpeechSegment: Equatable {
    public var file: Int
    public var sourceIn: Double
    public var startFrame: Int
    public var frames: Int
}

public struct SpokenWord: Equatable {
    public var text: String
    public var start: Double   // on the timeline
    public var end: Double
}

public struct SpeechCut {
    public var segments: [SpeechSegment] = []
    public var words: [SpokenWord] = []
    public var frames: Int { segments.last.map { $0.startFrame + $0.frames } ?? 0 }
    public var seconds: Double { Double(frames) / Double(Zones.fps) }
}

public enum SpeechEditor {
    static let fillers: [String: [[String]]] = [
        "sr": [["ovaj"], ["znaci"], ["hm"], ["hmm"], ["em"], ["eee"], ["aaa"], ["mmm"], ["mislim"], ["ono"], ["brate"], ["kao", "ono"]],
        "en": [["um"], ["uh"], ["uhm"], ["erm"], ["hmm"], ["like"], ["basically"], ["you", "know"], ["i", "mean"], ["sort", "of"]],
    ]

    /// Marks filler words and repeated attempts. It never cuts by itself, the user confirms.
    static func suggest(_ w: inout [Word], language: String) {
        let k = w.map { Keywords.key($0.text) }
        for i in w.indices {
            for f in fillers[language] ?? [] where i + f.count <= w.count && Array(k[i..<(i + f.count)]) == f {
                for j in i..<(i + f.count) { w[j].hint = "poštapalica" }
            }
            for n in stride(from: 6, through: 1, by: -1) where i + 2 * n <= w.count {
                guard w[i].file == w[i + 2 * n - 1].file, k[i..<(i + n)] == k[(i + n)..<(i + 2 * n)],
                      n > 1 || k[i].count > 2 else { continue }
                for j in i..<(i + n) { w[j].hint = "ponavljanje" } // the last attempt is usually the good one
                break
            }
        }
    }

    /// Applies an edited sentence: unchanged words keep their time, new ones share the gap between them.
    public static func retime(_ old: [Word], text: String) -> [Word] {
        let new = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = old.first, let last = old.last, !new.isEmpty else { return old }
        if new.count == old.count { return zip(old, new).map { var w = $0; w.text = $1; return w } }
        let a = old.map { Keywords.key($0.text) }, b = new.map { Keywords.key($0) }
        var t = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) { for j in stride(from: b.count - 1, through: 0, by: -1) {
            t[i][j] = a[i] == b[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
        } }
        var out = [Word?](repeating: nil, count: b.count), i = 0, j = 0
        while i < a.count && j < b.count {
            if a[i] == b[j] { var w = old[i]; w.text = new[j]; out[j] = w; i += 1; j += 1 }
            else if t[i + 1][j] >= t[i][j + 1] { i += 1 } else { j += 1 }
        }
        j = 0
        while j < b.count {
            if out[j] != nil { j += 1; continue }
            var e = j; while e < b.count, out[e] == nil { e += 1 }
            let from = j > 0 ? out[j - 1]!.end : first.start
            let to = max(from + 0.05, e < b.count ? out[e]!.start : last.end), step = (to - from) / Double(e - j)
            for k in j..<e { out[k] = Word(text: new[k], start: from + Double(k - j) * step, end: from + Double(k - j + 1) * step, file: first.file) }
            j = e
        }
        return out.compactMap { $0 }
    }

    /// Shortens long pauses to `pause` seconds and drops the words marked as cut.
    public static func cut(words: [Word], silences: [[ClosedRange<Double>]], durations: [Double], pause: Double) -> SpeechCut {
        var r = SpeechCut()
        let fps = Double(Zones.fps)
        for f in durations.indices {
            let w = words.filter { $0.file == f }
            guard let a = w.first(where: { !$0.cut }), let z = w.last(where: { !$0.cut }) else { continue }
            var drop: [ClosedRange<Double>] = []
            let head = max(0, a.start - 0.15), tail = min(durations[f], z.end + 0.35)
            for s in silences[f] where s.upperBound - s.lowerBound > pause + 0.1 && s.lowerBound > head && s.upperBound < tail {
                drop.append((s.lowerBound + pause * 0.55)...(s.upperBound - pause * 0.45))
            }
            var i = 0
            while i < w.count {
                guard w[i].cut else { i += 1; continue }
                var e = i; while e < w.count, w[e].cut { e += 1 }
                if i > 0, e < w.count {
                    let before = w[i].start - w[i - 1].end, after = w[e].start - w[e - 1].end
                    drop.append(w[i].start...(w[e - 1].end + max(0, before + after - pause)))
                }
                i = e
            }
            drop.sort { $0.lowerBound < $1.lowerBound }
            var keep: [(Double, Double)] = [], at = head
            for d in drop { if d.lowerBound - at > 0.05 { keep.append((at, d.lowerBound)) }; at = max(at, d.upperBound) }
            if tail - at > 0.05 { keep.append((at, tail)) }
            for (s, e) in keep {
                let n = max(1, Int(((e - s) * fps).rounded())), start = r.frames
                r.segments.append(SpeechSegment(file: f, sourceIn: s, startFrame: start, frames: n))
                let base = Double(start) / fps
                for x in w where !x.cut && x.start >= s - 0.02 && x.start < e - 0.02 {
                    let b = base + x.start - s
                    r.words.append(SpokenWord(text: x.text, start: max(base, b), end: min(base + Double(n) / fps, base + max(x.end - s, x.start - s + 0.05))))
                }
            }
        }
        return r
    }
}
