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

    /// What people say when they notice a mistake and start again.
    static let corrections: [String: [[String]]] = [
        "sr": [["izvini"], ["izvinite"], ["izvinjavam", "se"], ["pardon"], ["cekaj"], ["cekajte"], ["stani"], ["ups"], ["jao"], ["ispocetka"], ["iz", "pocetka"],
               ["ajde", "ponovo"], ["ajmo", "ponovo"], ["idemo", "ponovo"], ["hocu", "reci"], ["hteo", "sam", "da", "kazem"], ["htela", "sam", "da", "kazem"]],
        "en": [["sorry"], ["i'm", "sorry"], ["excuse", "me"], ["pardon"], ["wait"], ["oops"], ["let", "me", "start", "again"], ["let", "me", "start", "over"],
               ["let", "me", "try", "again"], ["let", "me", "repeat"], ["one", "more", "time"], ["i", "meant"], ["scratch", "that"]],
    ].mapValues { $0.map { $0.map(Keywords.key) } }
    /// Words that people double on purpose, or that grammar doubles.
    static let doubled: Set<String> = ["da", "ne", "vrlo", "veoma", "jako", "mnogo", "bas", "malo", "polako", "brzo", "jedva", "samo", "sve", "hajde", "ajde", "ha",
                                       "yes", "no", "very", "really", "so", "many", "much", "long", "far", "had", "that", "bye", "go", "slowly"]
    public static let attempt = "raniji pokušaj", maybeAttempt = "možda raniji pokušaj", unwritten = "govor bez teksta"

    /// Cuts earlier attempts of a sentence that was started again, so only the last one stays. The words remain in the
    /// text, crossed out, and a click brings them back. Filler words and doubtful repeats are only suggested.
    static func suggest(_ w: inout [Word], language: String) {
        let k = w.map { Keywords.key($0.text) }
        for i in w.indices {
            for f in fillers[language] ?? [] where i + f.count <= w.count && Array(k[i..<(i + f.count)]) == f {
                for j in i..<(i + f.count) { w[j].hint = "poštapalica" }
            }
        }
        let same = Likeness(k)
        var left = Array(w.indices), again = true
        while again { // a cut attempt brings an even earlier one next to the good one
            again = false
            var i = 0
            while i < left.count {
                var found: Int?
                for j in (i + 1..<max(i + 1, min(left.count, i + 150))).reversed() where same(left[i], left[j]) {
                    if repeated(left, i, j, w, k, same, language) == attempt { found = j; break }
                }
                if let j = found {
                    for x in left[i..<j] { w[x].cut = true; w[x].hint = attempt }
                    left.removeSubrange(i..<j); again = true
                } else { i += 1 }
            }
        }
        for i in left.indices { // the doubtful ones, only for the user to decide
            for j in (i + 1..<max(i + 1, min(left.count, i + 40))).reversed() where same(left[i], left[j]) {
                if let why = repeated(left, i, j, w, k, same, language) { for x in left[i..<j] { w[x].hint = why }; break }
            }
        }
        pointOutLookalikes(&w, left, k)
    }

    /// Without a pause between two attempts the model often misspells one of them. Neighbouring stretches that sound
    /// nearly the same, letter by letter, are pointed out and never cut.
    private static func pointOutLookalikes(_ w: inout [Word], _ left: [Int], _ k: [String]) {
        let letters = left.map { Array(k[$0].utf8) }
        var found: [(from: Int, to: Int, score: Double)] = []
        for j in left.indices.dropFirst() {
            var next: [UInt8] = [], n = j
            while n < left.count, next.count < 120 { next += letters[n]; n += 1 }
            var a: [UInt8] = [], i = j - 1
            while i >= 0, j - i <= 20, a.count + letters[i].count <= 100, w[left[i]].hint != maybeAttempt {
                a = letters[i] + a
                if a.count >= 12, j - i > 1 {
                    // Edit distance to the closest beginning of what follows.
                    var row = Array(0...min(next.count, a.count + a.count / 3))
                    for x in a.indices {
                        var diagonal = row[0]; row[0] = x + 1
                        for y in 1..<max(1, row.count) { let up = row[y]; row[y] = min(up + 1, row[y - 1] + 1, diagonal + (a[x] == next[y - 1] ? 0 : 1)); diagonal = up }
                    }
                    let score = Double(row.min() ?? a.count) / Double(a.count)
                    if score <= 0.3 { found.append((i, j, score)) }
                }
                i -= 1
            }
        }
        for f in found.sorted(by: { ($0.score, $1.to - $1.from) < ($1.score, $0.to - $0.from) }) where !left[f.from..<f.to].contains(where: { w[$0].hint == maybeAttempt }) {
            for x in left[f.from..<f.to] { w[x].hint = maybeAttempt }
        }
    }

    /// Compares the words from `i` up to `j` with the words that follow from `j`.
    private static func repeated(_ left: [Int], _ i: Int, _ j: Int, _ w: [Word], _ k: [String], _ same: Likeness, _ language: String) -> String? {
        var end = j, corrected = false, trimmed = true
        while trimmed { // "um, sorry" between two attempts belongs to neither
            trimmed = false
            for (list, correction) in [(corrections, true), (fillers, false)] {
                for f in list[language] ?? [] where end - i > f.count && f.elementsEqual(left[(end - f.count)..<end].map { k[$0] }) {
                    end -= f.count; corrected = corrected || correction; trimmed = true
                }
            }
        }
        // The filler may be a real part of the sentence, so try with it too.
        let results = Set([end, j]).map { compare(left, i, $0, j, w, k, same, corrected: corrected) }
        return results.contains(attempt) ? attempt : results.compactMap { $0 }.first
    }

    private static func compare(_ left: [Int], _ i: Int, _ end: Int, _ j: Int, _ w: [Word], _ k: [String], _ same: Likeness, corrected: Bool) -> String? {
        let wa = Array(left[i..<end]), wb = Array(left[j..<min(left.count, j + end - i + 6)]), a = wa.map { k[$0] }, b = wb.map { k[$0] }
        let last = w[left[end - 1]], n = a.count
        // Both sides already matched one word earlier, so the attempt does not begin here.
        if i > 0, i < j - 1, same(left[i - 1], left[j - 1]) { return nil }
        if Set(a).count == 1 { // one word said twice: a slip of the tongue, or on purpose
            guard n == 1, a[0] == b[0] else { return nil }
            if corrected || (!last.endsPhrase && w[wb[0]].text.first?.isLetter ?? false && !doubled.contains(a[0]) && !a[0].contains(where: \.isNumber)) { return attempt }
            return a[0].count > 2 ? "ponavljanje" : nil
        }
        let run = zip(wa, wb).prefix { same($0, $1) }.count
        if run == n { // "again and again and again" is one thought
            return n == 2 && b.count > 2 && b[2] == a[0] && ["i", "and", "pa", "po", "by"].contains(a[1]) ? nil : attempt
        }
        // Two sentences with the same ending are not an attempt: "Kafa košta dva evra. Čaj košta dva evra."
        let first = w[left[i]]
        let begins = i == 0 || w[left[i - 1]].endsPhrase || w[left[i - 1]].file != first.file || first.start - w[left[i - 1]].end > 0.3
        let sameWord = i > 0 && k[left[j - 1]].count > 3 && k[left[i - 1]].hasSuffix(k[left[j - 1]]) // it went on from the middle of a word
        guard begins || sameWord || run >= 8 || !left[i..<(end - 1)].contains(where: { w[$0].endsSentence }) else { return nil }
        // The new attempt goes on where the earlier one stopped with other words. A list ends each sentence at the same place.
        func further(_ m: Int) -> Bool { b.count >= m + 2 && !left[(j + m - 1)...(j + m)].contains { w[$0].endsPhrase } }
        // The last word is often broken off in the middle.
        let brokenWord = ["-", "…", "...", "–", "—"].contains { last.text.hasSuffix($0) }, open = brokenWord || !last.endsPhrase
        if run == n - 1, run >= 2, run < b.count {
            let start = a[run].commonPrefix(with: b[run]).count
            if brokenWord || start >= min(3, a[run].count, b[run].count) || (run >= 3 && start >= 2 && further(n)) { return attempt }
        }
        if n - run <= (begins || run >= 5 ? max(2, run / 3) : 1), run >= (corrected ? 1 : open ? 3 : 4), corrected || open || further(n) { return attempt }

        // A corrected word in the middle: nearly everything is the same, up to the end.
        var t = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: n + 1)
        for x in 1...n {
            for y in 1...b.count { t[x][y] = same(wa[x - 1], wb[y - 1]) ? t[x - 1][y - 1] + 1 : max(t[x - 1][y], t[x][y - 1]) }
        }
        var m = 1
        for y in 1...b.count where 2 * t[n][y] - y >= 2 * t[n][m] - m { m = y }
        let alike = t[n][m], share = Double(alike) / Double(max(n, m))
        // Only a few words may differ; two long passages can share many words by chance.
        guard begins || run >= 4, run >= 2 || (a[0] == b[0] && n <= 12), max(n, m) - alike <= max(2, n / 5) else { return nil }
        if same(wa[n - 1], wb[m - 1]) {
            if alike >= 3, share >= 0.7, run >= 2 || open { return attempt }
            if n == 3 || n == 4, m == n, alike >= 2, run >= 1, share >= 0.66, further(m) { return attempt }
        } else if (alike >= 9 && share >= 0.9) || (brokenWord && alike >= 2 && share >= 0.5) { return attempt
        } else if alike >= 4, share >= 0.7, same(wa[n - 2], wb[m - 1]) || same(wa[n - 2], wb[max(0, m - 2)]), further(m) { return attempt }
        // The same beginning with another ending can be a correction, or a list on purpose.
        return run >= 4 && share >= 0.7 ? maybeAttempt : nil
    }

    /// Which words of a text are alike, worked out once.
    struct Likeness {
        private let id: [Int], table: [Bool], count: Int
        init(_ k: [String]) {
            var seen: [String: Int] = [:], words: [String] = []
            id = k.map { x in seen[x] ?? { seen[x] = words.count; words.append(x); return words.count - 1 }() }
            count = words.count
            var t = [Bool](repeating: false, count: words.count * words.count)
            for i in words.indices { for j in i..<words.count where similar(words[i], words[j]) { t[i * words.count + j] = true; t[j * words.count + i] = true } }
            table = t
        }
        func callAsFunction(_ i: Int, _ j: Int) -> Bool { table[id[i] * count + id[j]] }
    }
    /// The same word, also when the two attempts were written down a little differently ("svetlo", "svetlu").
    static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard abs(a.utf8.count - b.utf8.count) <= 4 else { return false }
        let x = Array(a), y = Array(b), long = max(x.count, y.count)
        guard min(x.count, y.count) >= 4, abs(x.count - y.count) <= 2, !(a + b).contains(where: \.isNumber) else { return false }
        var row = Array(0...y.count)
        for i in x.indices {
            var diagonal = row[0]; row[0] = i + 1
            for j in y.indices { let up = row[j + 1]; row[j + 1] = min(up + 1, row[j] + 1, diagonal + (x[i] == y[j] ? 0 : 1)); diagonal = up }
        }
        return Double(row[y.count]) <= Double(long) * (long < 8 ? 0.25 : 0.3)
    }

    /// Puts voice that has no text into the list of words, as an empty word that the user can cut or write down.
    static func mark(_ voice: [Word], in words: [Word]) -> [Word] {
        var out = words
        for var v in voice {
            let at = out.firstIndex { ($0.file, $0.start) > (v.file, v.start) } ?? out.count
            let before = at > 0 && out[at - 1].file == v.file ? at - 1 : nil
            if let b = before {
                if out[b].hint == attempt { continue } // it goes away with the cut attempt
                out[b].end = min(out[b].end, max(out[b].start + 0.05, v.start))
            }
            v.hint = unwritten
            // The reel begins with the first word of a recording and ends with the last one.
            v.cut = before == nil || !out[at...].contains { $0.file == v.file }
            out.insert(v, at: at)
        }
        return out
    }

    /// Applies an edited sentence: unchanged words keep their time, new ones share the gap between them.
    public static func retime(_ old: [Word], text: String) -> [Word] {
        let new = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = old.first, let last = old.last, !new.isEmpty else { return old }
        if new.count == old.count { return zip(old, new).map { var w = $0; w.text = $1; if w.hint == unwritten { w.hint = nil }; return w } }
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
            // Never reach back into a cut attempt.
            let before = w.last { $0.cut && $0.start < a.start }?.end ?? 0, after = w.first { $0.cut && $0.start > z.start }?.start ?? durations[f]
            let head = min(a.start, max(0, before, a.start - 0.15)), tail = max(z.end, min(durations[f], after, z.end + 0.35))
            for s in silences[f] where s.upperBound - s.lowerBound > pause + 0.1 && s.lowerBound > head && s.upperBound < tail {
                drop.append((s.lowerBound + pause * 0.55)...(s.upperBound - pause * 0.45))
            }
            var i = 0
            while i < w.count {
                guard w[i].cut else { i += 1; continue }
                var e = i; while e < w.count, w[e].cut { e += 1 }
                if i > 0, e < w.count {
                    // Keep only silence around the cut: an attempt often ends with a sound that is not a word.
                    // A word may be timed a little late, then the voice starts where the silence ends.
                    let breaks = silences[f].filter { $0.upperBound > w[i - 1].end && $0.lowerBound > w[i - 1].start && $0.lowerBound < w[i].start }
                    // A short silence can be inside the word ("roots"), the pause after it is longer.
                    let first = breaks.first { $0.upperBound - $0.lowerBound >= 0.25 } ?? breaks.first, from = first?.lowerBound ?? w[i - 1].end
                    let last = silences[f].last { $0.lowerBound < w[e].start && $0.upperBound > max(w[e].start - 0.5, w[e - 1].start) }
                    let to = min(w[e].start, last?.upperBound ?? w[e].start)
                    let before = min(pause * 0.55, max(0, min(first?.upperBound ?? from, w[i].start) - from))
                    let after = min(pause - before, max(0, to - max(last?.lowerBound ?? to, from)))
                    if to - after > from + before { drop.append((from + before)...(to - after)) }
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
                for x in w where !x.cut && !x.text.isEmpty && x.start >= s - 0.02 && x.start < e - 0.02 {
                    let b = base + x.start - s
                    r.words.append(SpokenWord(text: x.text, start: max(base, b), end: min(base + Double(n) / fps, base + max(x.end - s, x.start - s + 0.05))))
                }
            }
        }
        return r
    }
}
