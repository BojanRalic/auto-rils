import Foundation
import CoreGraphics

/// Small deterministic generator, so the same folder always gives the same reel.
struct Seeded: RandomNumberGenerator {
    var s: UInt64
    init(_ seed: Int) { s = UInt64(truncatingIfNeeded: seed) &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

public struct Shot {
    public var asset: MediaAsset
    public var start: Int, frames: Int
    public var sourceIn: Double
    public var zoomIn = true
    public var full = true
    public var end: Int { start + frames }
}

public struct MusicPiece { public var sourceIn: Double; public var start: Int; public var frames: Int }

public struct ReelPlan {
    public var frames = 0
    public var talking = false
    public var speech = SpeechCut()
    public var speechFiles: [MediaAsset] = []
    public var shots: [Shot] = []       // full-frame footage
    public var inserts: [Shot] = []     // bottom box while somebody talks
    public var captions: [CaptionCue] = []
    public var music: MediaAsset?
    public var musicPieces: [MusicPiece] = []
    public var musicStart = 0.0
    public var bpm: Double?
    public var logo: MediaAsset?
    /// Frame where the closing card starts; equals `frames` when there is none.
    public var cardStart = 0
    public var cardAsset: MediaAsset?
    /// Frame where "posle" begins.
    public var split: Int?
    public var sounds: [Int: (asset: MediaAsset, offset: Double)] = [:]
    public var tempo = Tempo.opusteno
    public var pins: [Pin] {
        shots.map { Pin(start: $0.start, frames: $0.frames, file: $0.asset.id, sourceIn: $0.sourceIn) }
            + inserts.map { Pin(start: $0.start, frames: $0.frames, file: $0.asset.id, sourceIn: $0.sourceIn, insert: true, full: $0.full) }
    }
    public var warnings: [String] = []
    public var seconds: Double { Double(frames) / Double(Zones.fps) }
}

public enum Rhythm {
    static let fps = Double(Zones.fps)

    /// Cut points in frames, first 0 and last `total`.
    public static func cuts(total: Int, beats: Beats?, musicStart: Double, words: [SpokenWord], settings s: ReelSettings, seed: Int) -> [Int] {
        var rng = Seeded(seed)
        let end = Double(total) / fps
        // Limits the user can reach by hand may cross; the shorter one wins.
        let lo = min(s.minShot, s.maxShot), hi = max(s.minShot, s.maxShot)
        var grid: [(t: Double, e: Double)] = []
        var firstBar = 0
        if let b = beats {
            for i in b.times.indices where b.times[i] - musicStart > -0.05 && b.times[i] - musicStart < end {
                if grid.isEmpty { firstBar = ((b.downbeat - i) % 4 + 4) % 4 }
                grid.append((max(0, b.times[i] - musicStart), b.energy[i]))
            }
            // The song repeats when it is shorter than the reel; carry the pulse on.
            if grid.count > 4, let l = grid.last, l.t < end - 1 {
                let p = (l.t - grid[0].t) / Double(grid.count - 1)
                var t = l.t + p; while t < end { grid.append((t, 0.5)); t += p }
            }
        }
        func vary() -> Double {
            let r = Double.random(in: 0..<1, using: &rng)
            return r < s.variation / 2 ? 0.5 : r < s.variation ? 1.5 : 1
        }
        var out = [0.0]
        if words.isEmpty, grid.count > 1 {
            var i = 0
            while true {
                let t = out.last!
                var n = Double(s.tempo.beats)
                if s.tempo == .energija { let e = grid[min(i, grid.count - 1)].e; n = e > 0.85 ? 1 : e > 0.6 ? 2 : e > 0.3 ? 4 : 8 }
                if s.fastStart, t < 3 { n /= 2 }
                let v = vary()
                n = n >= 2 ? n * v : n
                var j = i + max(1, Int(n.rounded()))
                // Long shots start on a bar whenever the bar is one beat away.
                if n >= 4 { for d in [0, 1, -1] where (j + d - firstBar) % 4 == 0 && j + d > i { j += d; break } }
                while j < grid.count, grid[j].t - t < lo { j += 1 }
                while j > i + 1, j < grid.count, grid[j].t - t > hi, grid[j - 1].t - t >= lo { j -= 1 }
                guard j < grid.count, end - grid[j].t >= lo else { break }
                out.append(grid[j].t); i = j
            }
        } else {
            // Speech leads: cut where a thought ends, on the closest beat.
            var stops: [(t: Double, w: Double)] = []
            for i in words.indices.dropLast() {
                let gap = words[i + 1].start - words[i].end, text = words[i].text, next = words[i + 1].text
                let w = text.closes(before: next) ? 0.0 : text.closes(",;:", before: next) || gap > 0.25 ? 0.4 : 1.6
                stops.append((words[i + 1].start - min(0.06, max(0, gap) / 2), w))
            }
            while true {
                let t = out.last!
                var want = s.tempo.speechSeconds * (s.fastStart && t < 3 ? 0.6 : 1) * vary()
                if s.tempo == .energija, let g = grid.last(where: { $0.t <= t }) { want *= 1.5 - g.e }
                want = max(lo, min(hi, want))
                guard end - (t + want) > lo else { break }
                var next = t + want
                if let c = stops.filter({ $0.t - t >= lo && $0.t - t <= hi && end - $0.t >= lo })
                    .min(by: { abs($0.t - next) + $0.w < abs($1.t - next) + $1.w }), abs(c.t - next) < max(1.5, want) { next = c.t }
                if let b = grid.min(by: { abs($0.t - next) < abs($1.t - next) }), abs(b.t - next) <= 0.3, b.t - t >= lo { next = b.t }
                out.append(next)
            }
        }
        // Nobody should stare at one picture longer than the limit, also at the very end.
        var k = 1
        out.append(end)
        while k < out.count {
            if out[k] - out[k - 1] > hi * 1.25 { out.insert((out[k] + out[k - 1]) / 2, at: k) } else { k += 1 }
        }
        var f = out.map { Int(($0 * fps).rounded()) }
        f[f.count - 1] = total
        return f.enumerated().filter { $0.offset == 0 || $0.element > f[$0.offset - 1] }.map(\.element)
    }
}

final class ShotPicker {
    let pool: [MediaAsset]
    private var used: [String: [ClosedRange<Double>]] = [:]
    private var count: [String: Int] = [:]
    private let quality: [String: Double]
    var repeats = 0
    static let fps = Double(Zones.fps)

    init(_ pool: [MediaAsset], recent: Set<String> = [], variant: Int = 0) {
        self.pool = pool
        var q = Self.scores(pool)
        if !recent.isEmpty { for a in pool where recent.contains(a.fingerprint) { q[a.id]! -= 2 } }
        if variant > 0 { // other versions put other shots first
            var rng = Seeded(variant * 101)
            for a in pool { q[a.id]! += Double.random(in: -0.7...0.7, using: &rng) }
        }
        quality = q
    }

    static func scores(_ pool: [MediaAsset]) -> [String: Double] {
        let sharp = pool.map { ColorPlanner.median($0.stats.map(\.sharpness)) }.sorted()
        return Dictionary(uniqueKeysWithValues: pool.map { a in
            let s = ColorPlanner.median(a.stats.map(\.sharpness))
            let rank = Double(sharp.firstIndex { $0 >= s } ?? 0) / Double(max(1, pool.count - 1))
            let light = 1 - abs(ColorPlanner.median(a.stats.map(\.luma)) - 120) / 135
            let face = a.stats.contains { $0.eyes != nil } ? 0.25 : 0
            let sat = min(0.5, ColorPlanner.median(a.stats.map(\.saturation)))
            return (a.id, rank * 0.5 + light * 0.5 + face + sat * 0.6 + (a.kind == .video ? 0.3 : 0))
        })
    }

    /// Best free stretch of a clip. The first and last 0.3 s are skipped: hands shake while pressing the button.
    func window(_ a: MediaAsset, _ len: Double, allowOverlap: Bool) -> Double? {
        guard a.kind == .video else { return 0 }
        let edge = a.duration > len + 0.7 ? 0.3 : 0.0
        guard a.duration - edge * 2 >= len else { return nil }
        let sharp = max(1, a.stats.map(\.sharpness).max() ?? 1), mid = max(1, ColorPlanner.median(a.stats.map(\.motion)))
        var best: (Double, Double)?
        for t in stride(from: edge, through: a.duration - edge - len, by: 0.25) {
            let r = t...(t + len)
            let over = (used[a.id] ?? []).map { max(0, min($0.upperBound, r.upperBound) - max($0.lowerBound, r.lowerBound)) }.reduce(0, +)
            if over > 0.05 && !allowOverlap { continue }
            let near = a.stats.filter { $0.time >= t - 0.4 && $0.time <= t + len + 0.4 }
            let s = near.isEmpty ? 0.5 : near.map { $0.sharpness / sharp - 0.4 * max(0, $0.motion / mid - 2) - $0.clipped }.reduce(0, +) / Double(near.count)
            let v = s - over / len * 2
            if best == nil || v > best!.1 + 0.001 { best = (t, v) }
        }
        return best?.0
    }

    func take(_ a: MediaAsset, start: Int, frames: Int, at wanted: Double? = nil) -> Shot? {
        let len = Double(frames) / Self.fps
        var t = wanted.flatMap { a.kind == .photo ? 0 : $0 + len <= a.duration + 0.01 ? $0 : nil } ?? window(a, len, allowOverlap: false)
        if t == nil { t = window(a, len, allowOverlap: true); if t != nil { repeats += 1 } }
        guard let at = t else { return nil }
        if a.kind == .photo, count[a.id] != nil { repeats += 1 }
        used[a.id, default: []].append(at...(at + len)); count[a.id, default: 0] += 1
        return Shot(asset: a, start: start, frames: frames, sourceIn: at, zoomIn: count.values.reduce(0, +) % 2 == 0)
    }

    func next(frames: Int, after last: MediaAsset?) -> MediaAsset? {
        let len = Double(frames) / Self.fps
        func rank(_ a: MediaAsset) -> Double {
            var r = quality[a.id]! - Double(count[a.id] ?? 0) * 3
            if a.id == last?.id { r -= 10 }
            if let l = last, a.kind == l.kind, (a.hash ^ l.hash).nonzeroBitCount < 10 { r -= 1.5 } // neighbours should differ
            if window(a, len, allowOverlap: false) == nil || (a.kind == .photo && count[a.id] != nil) { r -= 4 }
            return r
        }
        return pool.filter { window($0, len, allowOverlap: true) != nil }.max { rank($0) < rank($1) }
    }
}

public enum Planner {
    static let fps = Double(Zones.fps)

    /// "01 plaza.mp4" and "2_most.jpg" have a fixed place. Camera names such as 20261112_1030 do not count.
    static func number(_ name: String) -> Int? {
        let d = name.prefix { $0.isNumber }
        guard (1...3).contains(d.count), " _-.".contains(name.dropFirst(d.count).first ?? " ") else { return nil }
        return Int(d)
    }

    static func match(_ a: MediaAsset, _ words: [SpokenWord]) -> [SpokenWord] {
        let t = Keywords.tokens(a.name)
        return t.isEmpty ? [] : words.indices.filter { i in
            var k = Keywords.key(words[i].text)
            // "mora" is a verb, unless a preposition makes it the sea: "pored mora".
            if k == "mora", i > 0, Keywords.beforeNoun.contains(Keywords.key(words[i - 1].text)) { k = "moru" }
            return t.contains { Keywords.matches($0, k) }
        }.map { words[$0] }
    }

    /// Puts back the shots of the last version, with the ones the user replaced.
    static func pinned(_ pins: [Pin], pool: [MediaAsset], cover range: Range<Int>, cuts: [Int]) -> [Shot]? {
        let p = pins.filter { !$0.insert }.sorted { $0.start < $1.start }
        guard p.first?.start == range.lowerBound, p.last.map({ $0.start + $0.frames }) == range.upperBound,
              zip(p, p.dropFirst()).allSatisfy({ $0.start + $0.frames == $1.start }),
              Set(cuts).isSubset(of: Set(p.map(\.start) + [range.upperBound])) else { return nil }
        let picker = ShotPicker(pool)
        var out: [Shot] = []
        for x in p {
            let shot = pool.first { $0.id == x.file }.flatMap { picker.take($0, start: x.start, frames: x.frames, at: x.sourceIn) }
                ?? picker.next(frames: x.frames, after: out.last?.asset).flatMap { picker.take($0, start: x.start, frames: x.frames) }
            guard let shot else { return nil }
            out.append(shot)
        }
        return out
    }

    static func fullFrame(cuts: [Int], pool: [MediaAsset], words: [SpokenWord], warnings: inout [String],
                          recent: Set<String> = [], variant: Int = 0, chronological: Bool = false) throws -> [Shot] {
        guard !pool.isEmpty else { throw RilsError("Nema nijednog kadra. Dodaj snimke ili slike u podfolder „kadrovi“.") }
        let picker = ShotPicker(pool, recent: recent, variant: variant)
        var slots = zip(cuts, cuts.dropFirst()).map { (start: $0, end: $1) }
        var fixed = [MediaAsset?](repeating: nil, count: slots.count)
        let numbered = pool.filter { number($0.name) != nil }.sorted { number($0.name)! < number($1.name)! }
        for (i, a) in numbered.enumerated() where i < slots.count { fixed[i] = a }
        if numbered.count > slots.count { warnings.append("Broj numerisanih fajlova koji nisu stali: \(numbered.count - slots.count). Brži ritam ili duži rils prikazuje više njih.") }
        if chronological {
            // Every shot once, in the order it was filmed; when there are too many, evenly thinned.
            let line = pool.filter { number($0.name) == nil }.sorted { $0.created < $1.created }
            let open = slots.indices.filter { fixed[$0] == nil }
            if !line.isEmpty { for (k, i) in open.enumerated() { fixed[i] = line[min(line.count - 1, k * line.count / max(1, open.count))] } }
        }
        for a in pool where number(a.name) == nil && !chronological {
            for w in match(a, words) {
                if let i = slots.firstIndex(where: { Double($0.start) / fps <= w.start + 0.1 && Double($0.end) / fps > w.start + 0.1 }), fixed[i] == nil {
                    fixed[i] = a; break
                }
            }
        }
        let reserved = Set(fixed.compactMap { $0?.id })
        var out: [Shot] = [], i = 0
        while i < slots.count {
            let s = slots[i], n = s.end - s.start
            let wish = fixed[i]
            if let w = wish, let shot = picker.take(w, start: s.start, frames: n) { out.append(shot); i += 1; continue }
            // A numbered or named clip that is too short plays in full, the rest of the slot goes to the next shot.
            var a = wish
            if a == nil {
                a = picker.next(frames: n, after: out.last?.asset)
                if let c = a, reserved.contains(c.id), let other = pool.filter({ !reserved.contains($0.id) && $0.id != out.last?.asset.id })
                    .first(where: { picker.window($0, Double(n) / fps, allowOverlap: false) != nil }) { a = other }
            }
            if let c = a, let shot = picker.take(c, start: s.start, frames: n) { out.append(shot); i += 1; continue }
            let c = a ?? pool.max { $0.duration < $1.duration }!
            let part = Int(c.duration * fps) - 1
            guard part >= 6, part < n, let shot = picker.take(c, start: s.start, frames: part) else {
                throw RilsError("Snimci su prekratki za ovu dužinu rilsa. Dodaj još materijala.")
            }
            out.append(shot)
            slots[i].start += part; fixed[i] = nil
        }
        if picker.repeats > 0 { warnings.append("Malo materijala. Broj ponovljenih kadrova: \(picker.repeats).") }
        return out
    }

    static func inserts(pool: [MediaAsset], words: [SpokenWord], total: Int, settings s: ReelSettings, warnings: inout [String],
                        recent: Set<String> = [], variant: Int = 0) -> [Shot] {
        guard !pool.isEmpty else { return [] }
        let picker = ShotPicker(pool)
        let len = max(2, min(4, s.tempo.speechSeconds)), end = Double(total) / fps
        var rng = Seeded(variant * 101)
        var out: [Shot] = [], left = variant == 0 ? pool : pool.shuffled(using: &rng)
        func free(_ t: Double) -> Bool {
            t >= 0 && t + len < end - 0.3 && out.allSatisfy { t + len + 0.8 <= Double($0.start) / fps || t >= Double($0.end) / fps + 0.8 }
        }
        func add(_ a: MediaAsset, _ t: Double) {
            let n = Int((min(len, a.kind == .video ? a.duration - 0.05 : len) * fps).rounded(.down))
            guard n > 20, let shot = picker.take(a, start: Int((t * fps).rounded()), frames: n) else { return }
            out.append(shot); left.removeAll { $0.id == a.id }
        }
        for a in pool { if let w = match(a, words).first(where: { free($0.start - 0.1) }) { add(a, max(0, w.start - 0.1)) } }
        func turn(_ a: MediaAsset) -> (Int, Int, String) { (number(a.name) ?? 999, recent.contains(a.fingerprint) ? 1 : 0, variant == 0 ? a.name : "") }
        left = left.enumerated().sorted { let a = turn($0.element), b = turn($1.element); return a == b ? $0.offset < $1.offset : a < b }.map(\.element)
        let starts = words.indices.filter { $0 > 0 && words[$0 - 1].text.closes(".!?…,;:", before: words[$0].text) }.map { words[$0].start }
        var t = 3.0 // the speaker opens the reel alone
        while let a = left.first, t + len < end - 0.3 {
            let at = starts.filter { abs($0 - t) < s.tempo.insertEvery / 2 && free($0) }.min { abs($0 - t) < abs($1 - t) } ?? t
            if free(at) { add(a, at); left.removeAll { $0.id == a.id } }
            t = max(t, at) + s.tempo.insertEvery
        }
        if !left.isEmpty { warnings.append("Broj umetaka koji nisu stali: \(left.count). Brži ritam prikazuje više njih.") }
        out.sort { $0.start < $1.start }
        for i in out.indices { out[i].full = s.insertStyle == .full || s.insertStyle == .mix && i % 2 == 1 }
        return out
    }

    public static func plan(assets all: [MediaAsset], project p: ReelProject, silences: [[ClosedRange<Double>]], beats: Beats?,
                            sounds: [(asset: MediaAsset, offset: Double)] = [], recent: Set<String> = [], variant: Int = 0) throws -> ReelPlan {
        var s = p.settings
        // Version B is faster with another opening, version C keeps the pace and opens differently again.
        if variant == 1 { s.tempo = switch s.tempo { case .mirno: .opusteno; case .opusteno, .energija, .brzo: .zivahno; case .zivahno: .brzo } }
        if variant == 2, s.insertStyle != .mix { s.insertStyle = s.insertStyle == .box ? .full : .box }
        let on = all.filter { p.isOn($0) }
        var r = ReelPlan()
        r.tempo = s.tempo
        let camera = on.filter { $0.role == .kamera && $0.kind == .video && $0.hasAudio }
        let voice = on.filter { $0.role == .glas }
        r.talking = !camera.isEmpty
        r.speechFiles = r.talking ? camera : voice
        for (i, x) in sounds.enumerated() where x.asset.role == .glas && r.talking { r.sounds[i] = x }
        if r.talking, !voice.isEmpty, r.sounds.isEmpty { r.warnings.append("Glas iz foldera „glas“ ne poklapa se sa snimkom, pa koristim zvuk kamere.") }
        r.logo = s.showLogo || s.endCard ? on.first { $0.role == .logo } : nil
        r.music = on.first { $0.role == .muzika }
        if on.filter({ $0.role == .muzika }).count > 1 { r.warnings.append("U folderu „muzika“ ima više pesama. Koristim prvu uključenu.") }
        let footage = on.filter { $0.role == .kadrovi }

        if !r.speechFiles.isEmpty {
            guard let w = p.words, p.transcribedFiles == r.speechFiles.map(\.url.lastPathComponent) else { throw RilsError("Prvo prepoznaj govor.") }
            r.speech = SpeechEditor.cut(words: w, silences: silences, durations: r.speechFiles.map(\.duration), pause: s.pauseSeconds)
            for x in w where x.hint == SpeechEditor.unwritten && !x.cut {
                r.warnings.append("U snimku \(r.speechFiles[x.file].url.lastPathComponent) na \(ReelBuilder.clock(x.start)) čuje se govor kog nema u tekstu.")
            }
            guard r.speech.frames > 0 else { throw RilsError("U snimku nema prepoznatog govora.") }
            r.frames = r.speech.frames + (r.talking ? 0 : Int(0.6 * fps))
            if r.seconds > Zones.maxSeconds {
                throw RilsError("Govor traje \(Int(r.seconds)) s, a rils može najviše \(Int(Zones.maxSeconds)) s. Iseci još \(Int((r.seconds - Zones.maxSeconds).rounded(.up))) s u delu Tekst.")
            }
        } else {
            r.frames = Int(min(Zones.maxSeconds, max(3, s.lengthWithoutVoice)) * fps)
        }

        let content = r.frames
        let card = s.endCard ? min(Int(2.6 * fps), Int(Zones.maxSeconds * fps) - (r.speechFiles.isEmpty ? 0 : r.frames)) : 0
        if card > 30, !r.speechFiles.isEmpty { r.frames += card }
        else if s.endCard, !r.speechFiles.isEmpty { r.warnings.append("Za završni kadar nema mesta, govor već traje skoro 180 s.") }

        if let m = r.music {
            let length = min(r.seconds, m.duration)
            r.musicStart = s.musicStart.map { max(0, min($0, m.duration - 1)) }
                ?? beats.map { AudioAnalysis.strongestStart($0, length: length, songLength: m.duration) } ?? 0
            r.bpm = beats?.bpm
            // Without speech the reel ends on a bar, so the last cut and the music stop together.
            if r.speechFiles.isEmpty, let b = beats {
                let bars = stride(from: b.downbeat, to: b.times.count, by: 4).map { b.times[$0] - r.musicStart }.filter { $0 > r.seconds * 0.8 && $0 <= r.seconds + 0.05 }
                if let e = bars.last { r.frames = Int((e * fps).rounded()) }
            }
            // A short song starts again from its first strong bar.
            var at = 0, from = r.musicStart
            let loop = beats.map { $0.times[min($0.downbeat, $0.times.count - 1)] } ?? 0
            while at < r.frames {
                let n = min(r.frames - at, Int((m.duration - from) * fps))
                guard n > 0 else { break }
                r.musicPieces.append(MusicPiece(sourceIn: from, start: at, frames: n)); at += n
                if m.duration - loop < 2 { break }
                from = loop
            }
            if r.musicPieces.count > 1 { r.warnings.append("Pesma je kraća od rilsa, pa se ponavlja.") }
        }

        if card > 30 {
            r.cardStart = r.speechFiles.isEmpty ? r.frames - card : content
            // Without speech the card arrives on a beat.
            if r.speechFiles.isEmpty, let b = beats, r.music != nil, let t = b.times.map({ Int((($0 - r.musicStart) * fps).rounded()) }).min(by: { abs($0 - r.cardStart) < abs($1 - r.cardStart) }), abs(t - r.cardStart) < 12 { r.cardStart = t }
        } else { r.cardStart = r.frames }

        let seed = footage.map(\.name.count).reduce(content, +) + variant * 7919
        let pins = variant == p.pinVariant ? p.pins : []
        if r.talking {
            let kept = pins.filter { $0.insert && $0.start + $0.frames <= r.cardStart }
            let picker = ShotPicker(footage)
            r.inserts = kept.isEmpty ? inserts(pool: footage, words: r.speech.words, total: r.cardStart, settings: s, warnings: &r.warnings, recent: recent, variant: variant)
                : kept.compactMap { x in footage.first { $0.id == x.file }.flatMap { picker.take($0, start: x.start, frames: x.frames, at: x.sourceIn) }.map { var y = $0; y.full = x.full; return y } }
        } else {
            let c = Rhythm.cuts(total: r.cardStart, beats: r.music == nil ? nil : beats, musicStart: r.musicStart, words: r.speech.words, settings: s, seed: seed)
            let old = pins.isEmpty ? nil : pinned(pins, pool: footage, cover: 0..<r.cardStart, cuts: c)
            if !pins.isEmpty, old == nil { r.warnings.append("Ritam ili dužina su promenjeni, pa su zamenjeni kadrovi izabrani ponovo.") }
            if s.beforeAfter {
                let pre = footage.filter { $0.side == "pre" }, post = footage.filter { $0.side == "posle" }
                guard !pre.isEmpty, !post.isEmpty else { throw RilsError("Za „Pre i posle“ stavi snimke u podfoldere „pre“ i „posle“, ili te reči u imena fajlova.") }
                guard c.count > 2 else { throw RilsError("Rils je prekratak za „Pre i posle“. Izaberi brži ritam ili veću dužinu.") }
                let m = c.indices.dropFirst().dropLast().min { abs(c[$0] - r.cardStart / 2) < abs(c[$1] - r.cardStart / 2) }!
                r.split = c[m]
                r.shots = try old ?? fullFrame(cuts: Array(c[...m]), pool: pre, words: r.speech.words, warnings: &r.warnings, recent: recent, variant: variant)
                    + fullFrame(cuts: Array(c[m...]), pool: post, words: r.speech.words, warnings: &r.warnings, recent: recent, variant: variant)
            } else {
                r.shots = try old ?? fullFrame(cuts: c, pool: footage, words: r.speech.words, warnings: &r.warnings, recent: recent, variant: variant, chronological: s.chronological)
            }
        }
        if card > 30 { r.cardAsset = (r.shots.map(\.asset) + footage).first { $0.kind == .photo || $0.duration > 3.2 } }
        if s.captions { r.captions = CaptionPlanner.plan(r.speech.words, settings: s, talking: r.talking, totalFrames: r.cardStart) }
        return r
    }
}
