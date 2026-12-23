import Foundation
import CoreGraphics

public enum ReelBuilder {
    static let tick = 254_016_000_000 / Zones.fps
    static let W = Double(Zones.frame.width), H = Double(Zones.frame.height)
    static let voiceTarget = -17.0

    struct Placement: Equatable { var scale: Double; var x: Double; var y: Double }

    /// Fills the frame and keeps the point of interest inside it.
    static func cover(_ a: MediaAsset, focusX: Double) -> Placement {
        let k = max(W / a.width, H / a.height), w = a.width * k
        let x = W / 2 + (0.5 - focusX) * w, room = max(0, (w - W) / 2)
        return Placement(scale: k * 100, x: max(W / 2 - room, min(W / 2 + room, x)), y: H / 2)
    }
    /// Moves and enlarges (up to 120 %) a talking clip until the eyes sit in the green eye zone.
    static func eyes(_ a: MediaAsset, extra: Double = 1) -> (Placement, Bool) {
        let pts = a.stats.compactMap(\.eyes)
        let ex = pts.isEmpty ? 0.5 : ColorPlanner.median(pts.map { Double($0.x) }), ey = pts.isEmpty ? 0.35 : ColorPlanner.median(pts.map { Double($0.y) })
        let base = max(W / a.width, H / a.height), goal = Double(Zones.eyes.midY)
        func at(_ z: Double) -> (Placement, Double) {
            let w = a.width * base * z, h = a.height * base * z, rx = max(0, (w - W) / 2), ry = max(0, (h - H) / 2)
            let x = max(W / 2 - rx, min(W / 2 + rx, W / 2 + (0.5 - ex) * w)), y = max(H / 2 - ry, min(H / 2 + ry, goal + (0.5 - ey) * h))
            return (Placement(scale: base * z * 100, x: x, y: y), hypot(x + (ex - 0.5) * w - W / 2, y + (ey - 0.5) * h - goal))
        }
        // Do not enlarge for a few pixels.
        let zooms = pts.isEmpty ? [1.0] : Array(stride(from: 1.0, through: 1.2001, by: 0.02))
        let z = zooms.min { at($0).1 + ($0 - 1) * 200 < at($1).1 + ($1 - 1) * 200 }!
        let p = at(min(1.2, z * extra)).0, y = p.y + (ey - 0.5) * a.height * p.scale / 100
        return (p, !pts.isEmpty && y >= Double(Zones.eyes.minY) - 25 && y <= Double(Zones.eyes.maxY) + 25)
    }

    public struct Result: Codable, Equatable, Identifiable {
        public var id: String { url.path }
        public var url: URL, warnings: [String], seconds: Double, shots: Int
        public var pins: [Pin] = [], covers: [URL] = [], post = "", silent = false, letter = "", variant = 0
        public var preview: URL?, notes: [String] = []
    }

    public static func build(plan inPlan: ReelPlan, project p: ReelProject, assets: [MediaAsset], loudness: [String: Double], letter: String = "",
                             progress: @escaping (String, Double) -> Void) throws -> Result {
        let plan = inPlan, s = p.settings
        var warnings = plan.warnings
        try FileManager.default.createDirectory(at: p.workFolder, withIntermediateDirectories: true)
        let fc = try FilmCraft(); defer { fc.close() }
        let title = p.folder.lastPathComponent
        try fc.run("file.newProject", ["name": title])

        // Import only what the reel uses.
        var used: [MediaAsset] = [], seen = Set<String>()
        for a in plan.speechFiles + plan.shots.map(\.asset) + plan.inserts.map(\.asset) + plan.sounds.values.map(\.asset) + [plan.music, plan.logo, plan.cardAsset].compactMap({ $0 }) where seen.insert(a.id).inserted { used.append(a) }
        var items: [String: Int] = [:]
        for (i, a) in used.enumerated() {
            try Task.checkCancellation()
            progress("Ubacujem \(a.url.lastPathComponent)", 0.25 * Double(i) / Double(max(1, used.count)))
            let url = a.kind == .photo && a.role != .logo ? try uprightCopy(a, in: p.workFolder) : a.url
            guard let id = (try fc.run("file.import", ["paths": [url.path]])["items"] as? [Int])?.first else {
                throw RilsError("FilmCraft ne može da otvori fajl \(a.url.lastPathComponent).")
            }
            items[a.id] = id
        }
        try fc.run("file.newSequence", ["name": title, "width": Int(W), "height": Int(H), "fps": Zones.fps, "sampleRate": 48000, "video": 4, "audio": 4])
        for (t, n) in [("V1", "Kadrovi"), ("V2", "Umeci"), ("V3", "Naslov i logo"), ("V4", "Titl"), ("A1", "Glas"), ("A2", "Muzika"), ("A3", "Zvuk snimaka"), ("A4", "Efekti")] {
            try fc.run("timeline.setTrack", ["track": t, "name": n])
        }

        func ticks(_ seconds: Double) -> Int { Int((seconds * 254_016_000_000).rounded()) }
        func place(_ a: MediaAsset, _ track: String, start: Int, frames: Int, sourceIn: Double, video: Bool) throws -> Int {
            var q: [String: Any] = ["item": items[a.id]!, "track": track, "time": start * tick, "duration": frames * tick, "video": video, "audio": !video]
            if a.kind != .photo { q["sourceIn"] = ticks(sourceIn) }
            guard let c = (try fc.run("timeline.place", q)["clips"] as? [Int])?.first else { throw RilsError("Kadar \(a.url.lastPathComponent) nije postavljen.") }
            return c
        }
        func set(_ c: Int, _ e: String, _ k: String, _ v: Any) throws { try fc.run("effects.setParam", ["clip": c, "effect": e, "param": k, "value": v]) }
        func animate(_ c: Int, _ e: String, _ k: String, _ keys: [(Int, Any)]) throws {
            for (f, v) in keys { try fc.run("effects.setParam", ["clip": c, "effect": e, "param": k, "value": v, "time": f * tick, "keyframe": true]) }
        }
        func position(_ c: Int, _ m: Placement) throws { try set(c, "motion", "scale", m.scale); try set(c, "motion", "position", [m.x, m.y]) }

        let footage = plan.shots.map(\.asset) + plan.inserts.map(\.asset)
        let group = ColorPlanner.groupLuma(footage)
        func color(_ c: Int, _ a: MediaAsset) throws {
            let f = ColorPlanner.fix(for: a, groupLuma: a.role == .kamera ? 120 : group,
                                     whiteBalance: s.whiteBalance && !p.noWhiteBalance.contains(a.id), exposure: s.matchExposure)
            guard !f.isIdentity else { return }
            try fc.run("effects.apply", ["clips": [c], "effect": "lumetri"])
            for (k, v) in [("temperature", f.temperature), ("tint", f.tint), ("exposure", f.exposure)] where v != 0 { try set(c, "lumetri", k, v) }
        }

        // Picture
        if plan.talking {
            for a in plan.speechFiles {
                let ok = eyes(a).1
                if !ok { warnings.append("Oči u snimku \(a.url.lastPathComponent) nisu mogle da stanu u zonu ni uz uvećanje od 120 %.") }
            }
            var near = false
            for (i, g) in plan.speech.segments.enumerated() {
                let a = plan.speechFiles[g.file]
                near = s.punchIn && i > 0 && plan.speech.segments[i - 1].file == g.file ? !near : false
                let c = try place(a, "V1", start: g.startFrame, frames: g.frames, sourceIn: g.sourceIn, video: true)
                try position(c, eyes(a, extra: near ? 1.06 : 1).0); try color(c, a)
            }
        }
        for (i, shot) in plan.shots.enumerated() {
            try Task.checkCancellation()
            progress("Slažem kadar \(i + 1) od \(plan.shots.count)", 0.25 + 0.3 * Double(i) / Double(plan.shots.count))
            let a = shot.asset
            let near = a.stats.filter { $0.time >= shot.sourceIn - 0.4 && $0.time <= shot.sourceIn + Double(shot.frames) / 30 + 0.4 }
            let m = cover(a, focusX: ColorPlanner.median((near.isEmpty ? a.stats : near).map(\.focusX)))
            let c = try place(a, "V1", start: shot.start, frames: shot.frames, sourceIn: shot.sourceIn, video: true)
            try position(c, m); try color(c, a)
            if a.isLandscape && !s.cropLandscape {
                try fc.run("effects.apply", ["clips": [c], "effect": "gaussian_blur"])
                try set(c, "gaussian_blur", "blurriness", 60); try set(c, "gaussian_blur", "repeat_edge", true)
                let top = try place(a, "V2", start: shot.start, frames: shot.frames, sourceIn: shot.sourceIn, video: true)
                try set(top, "motion", "scale", W / a.width * 100); try color(top, a)
            } else if a.kind == .photo && s.photoMotion {
                let z = m.scale * (1 + min(0.08, 0.02 * Double(shot.frames) / 30 + 0.02))
                try animate(c, "motion", "scale", [(shot.start, shot.zoomIn ? m.scale : z), (shot.end - 1, shot.zoomIn ? z : m.scale)])
            }
            if s.clipSound, a.hasAudio {
                let n = try place(a, "A3", start: shot.start, frames: shot.frames, sourceIn: shot.sourceIn, video: false)
                try fc.run("clip.audioGain", ["clips": [n], "mode": "set", "db": -20])
            }
        }
        for shot in plan.inserts {
            let a = shot.asset, box = Zones.bottom
            let c = try place(a, "V2", start: shot.start, frames: shot.frames, sourceIn: shot.sourceIn, video: true)
            if shot.full {
                let m = cover(a, focusX: ColorPlanner.median(a.stats.map(\.focusX)))
                try position(c, m); try color(c, a)
                if a.kind == .photo && s.photoMotion { try animate(c, "motion", "scale", [(shot.start, m.scale), (shot.end - 1, m.scale * 1.06)]) }
                continue
            }
            // Crop to the box shape first, then scale: the rounded corners stay whole.
            let want = Double(box.width / box.height), have = a.width / a.height
            let focus = ColorPlanner.median(a.stats.map(\.focusX))
            var l = 0.0, t = 0.0, w = a.width, h = a.height
            if have > want { w = h * want; l = max(0, min(a.width - w, focus * a.width - w / 2)) } else { h = w / want; t = (a.height - h) * 0.4 }
            let k = Double(box.width) / w
            try fc.run("effects.apply", ["clips": [c], "effect": "rounded_crop"])
            for (n, v) in [("left", l / a.width), ("right", (a.width - w - l) / a.width), ("top", t / a.height), ("bottom", (a.height - h - t) / a.height)] {
                try set(c, "rounded_crop", n, v * 100)
            }
            try set(c, "rounded_crop", "radius", 28 / k)
            try set(c, "motion", "scale", k * 100)
            try set(c, "motion", "position", [Double(box.midX) + (a.width / 2 - l - w / 2) * k, Double(box.midY) + (a.height / 2 - t - h / 2) * k])
            try color(c, a)
            try animate(c, "opacity", "opacity", [(shot.start, 0), (shot.start + 7, 100), (shot.end - 7, 100), (shot.end - 1, 0)])
        }

        // Closing card: the first shot returns blurred and dark, so the reel can loop
        if plan.cardStart < plan.frames {
            let n = plan.frames - plan.cardStart
            var c: Int
            if let a = plan.cardAsset {
                c = try place(a, "V1", start: plan.cardStart, frames: min(n, a.kind == .photo ? n : Int(a.duration * 30) - 1), sourceIn: 0, video: true)
                var m = cover(a, focusX: 0.5); m.scale *= 1.15
                try position(c, m)
                try fc.run("effects.apply", ["clips": [c], "effect": "gaussian_blur"])
                try set(c, "gaussian_blur", "blurriness", 70); try set(c, "gaussian_blur", "repeat_edge", true)
                try fc.run("effects.apply", ["clips": [c], "effect": "lumetri"]); try set(c, "lumetri", "exposure", -1.3)
            } else {
                guard let item = try fc.run("file.newColorMatte", ["color": "#17171a", "seconds": Double(n) / 30])["item"] as? Int,
                      let k = (try fc.run("timeline.place", ["item": item, "track": "V1", "time": plan.cardStart * tick, "duration": n * tick, "video": true, "audio": false])["clips"] as? [Int])?.first
                else { throw RilsError("Završni kadar nije napravljen.") }
                c = k
            }
        }

        // Covers are taken now, while the picture has no text on it
        progress("Biram naslovne slike", 0.54)
        let url = nextVersion(in: p.workFolder, name: title + (letter.isEmpty ? "" : "-\(letter)"))
        let covers = try coverTimes(plan).enumerated().compactMap { i, f -> URL? in
            guard let png = try fc.image(seconds: (Double(f) + 0.5) / 30, side: 1920) else { return nil }
            let out = p.workFolder.appendingPathComponent("naslovne/\(url.deletingPathExtension().lastPathComponent)-\(i + 1).jpg")
            try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Cover.draw(png, text: s.coverText, settings: s, to: out)
            return out
        }

        // Headline for the first three seconds, then the logo
        let meter = TextMeter(font: s.font, style: s.fontStyle)
        func text(_ t: String, size: Double, baseline: Double, start: Int, end: Int, track: Int) throws -> Int {
            guard let c = try fc.run("graphics.newText", ["text": t, "position": [W / 2, baseline], "size": size, "font": s.font, "fontStyle": s.fontStyle,
                                                         "newClip": true, "track": track, "time": start * tick, "seconds": Double(end - start) / 30])["clip"] as? Int
            else { throw RilsError("Tekst „\(t)“ nije postavljen.") }
            try fc.run("graphics.set", ["clip": c, "props": ["align": "center", "position": [W / 2, baseline], "fill_color": s.textHex, "stroke": true, "stroke_color": "#000000",
                                                            "stroke_width": CaptionPlanner.outline * size / 84, "stroke_type": "Outer"]])
            return c
        }
        var logoFrom = 0
        let head = s.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        if !head.isEmpty {
            let end = min(plan.cardStart, plan.split ?? plan.cardStart, 3 * Zones.fps), (lines, size) = headline(head, meter)
            let c = try text(lines.joined(separator: "\n"), size: size, baseline: meter.baseline(center: Double(Zones.top.midY), lines: lines.count, size: size), start: 0, end: end, track: 2)
            try animate(c, "opacity", "opacity", [(end - 10, 100), (end - 1, 0)]) // visible from the first frame: it is also the cover
            logoFrom = end
        }
        if let m = plan.split { // "Pre" and "Posle" take the place of the logo
            let names = s.language == "en" ? ["Before", "After"] : ["Pre", "Posle"]
            for (t, from, to) in [(names[0], logoFrom, m), (names[1], m, plan.cardStart)] where to - from > 10 {
                _ = try text(t, size: 92, baseline: meter.baseline(center: Double(Zones.top.midY), lines: 1, size: 92), start: from, end: to, track: 2)
            }
        } else if s.showLogo, let l = plan.logo, plan.cardStart - logoFrom > 30 {
            let c = try place(l, "V3", start: logoFrom, frames: plan.cardStart - logoFrom, sourceIn: 0, video: true)
            let k = min(420 / l.width, 130 / l.height)
            try set(c, "motion", "scale", k * 100); try set(c, "motion", "position", [W / 2, Double(Zones.top.midY)])
            try animate(c, "opacity", "opacity", [(logoFrom, 0), (logoFrom + 12, 100)])
        }

        if plan.cardStart < plan.frames {
            let a = plan.cardStart, z = plan.frames, call = s.endText.trimmingCharacters(in: .whitespacesAndNewlines)
            func appear(_ c: Int, _ delay: Int) throws { try animate(c, "opacity", "opacity", [(a + delay, 0), (a + delay + 14, 100)]) }
            if let l = plan.logo {
                let c = try place(l, "V2", start: a, frames: z - a, sourceIn: 0, video: true)
                try set(c, "motion", "scale", min(520 / l.width, 300 / l.height) * 100); try set(c, "motion", "position", [W / 2, 760.0])
                try appear(c, 0)
            }
            if !call.isEmpty {
                let (lines, size) = headline(call, meter, wanted: 96)
                let y = plan.logo == nil ? 900.0 : 1040.0
                try appear(try text(lines.joined(separator: "\n"), size: size, baseline: meter.baseline(center: y, lines: lines.count, size: size), start: a, end: z, track: 2), 6)
                guard let bar = try fc.run("graphics.newRectangle", ["position": [W / 2, y + Double(lines.count) * meter.lineHeight(size) / 2 + 40], "size": [120, 10], "seconds": Double(z - a) / 30, "track": 3, "time": a * tick])["clip"] as? Int else { throw RilsError("Završni kadar nije napravljen.") }
                try fc.run("graphics.set", ["clip": bar, "props": ["fill_color": s.accentHex, "corner_radius": 5]])
                try appear(bar, 10)
            }
        }

        // Captions
        for (i, q) in plan.captions.enumerated() {
            try Task.checkCancellation()
            if i % 5 == 0 { progress("Pišem titl", 0.55 + 0.35 * Double(i) / Double(plan.captions.count)) }
            let order = q.lines.flatMap { $0 }
            let shown = order.map { CaptionPlanner.display(plan.speech.words[$0].text, last: false, phrase: s.captionStyle == .phrase) }
            var body = "", ranges: [(Int, Int)] = [], n = 0
            for (li, l) in q.lines.enumerated() {
                if li > 0 { body += "\n" }
                for wi in l.indices {
                    if wi > 0 { body += " " }
                    let from = body.count; body += shown[n]; ranges.append((from, body.count)); n += 1
                }
            }
            guard s.highlightWord else { _ = try text(body, size: q.size, baseline: q.baseline, start: q.start, end: q.end, track: 3); continue }
            var at = q.start
            for (k, w) in order.enumerated() {
                let end = k + 1 < order.count ? min(q.end, Int((plan.speech.words[order[k + 1]].start * 30).rounded())) : q.end
                guard end > at else { continue }
                let c = try text(body, size: q.size, baseline: q.baseline, start: at, end: end, track: 3)
                try fc.run("graphics.setCharStyle", ["clip": c, "layer": 0, "start": ranges[k].0, "end": ranges[k].1, "style": ["color": s.accentHex]])
                at = end; _ = w
            }
        }

        // Sound: the voice always leads
        progress("Podešavam zvuk", 0.92)
        var speechClips: [Int] = []
        for g in plan.speech.segments {
            let a = plan.speechFiles[g.file]
            var heard = a, from = g.sourceIn
            if let m = plan.sounds[g.file], from + m.offset >= 0, from + m.offset + Double(g.frames) / 30 <= m.asset.duration { heard = m.asset; from += m.offset }
            let c = try place(heard, "A1", start: g.startFrame, frames: g.frames, sourceIn: from, video: false)
            try fc.run("clip.audioGain", ["clips": [c], "mode": "set", "db": gain(loudness[heard.id], to: voiceTarget)])
            speechClips.append(c)
        }
        if !speechClips.isEmpty {
            try fc.run("essentialSound.setType", ["clips": speechClips, "type": "dialogue"])
            try fc.run("essentialSound.set", ["clips": speechClips, "key": "loudness.enabled", "value": false])
        }
        if let m = plan.music {
            var clips: [Int] = []
            for q in plan.musicPieces { clips.append(try place(m, "A2", start: q.start, frames: q.frames, sourceIn: q.sourceIn, video: false)) }
            try fc.run("clip.audioGain", ["clips": clips, "mode": "set", "db": gain(loudness[m.id], to: voiceTarget + (speechClips.isEmpty ? 1 : -2))])
            try fc.run("essentialSound.setType", ["clips": clips, "type": "music"])
            try fc.run("essentialSound.set", ["clips": clips, "key": "loudness.enabled", "value": false])
            if !speechClips.isEmpty {
                try fc.run("essentialSound.set", ["clips": clips, "key": "ducking.reduceDb", "value": s.musicLevel.duckDb + 2])
                try fc.run("essentialSound.generateDucking", ["clips": clips])
                // Make room for the consonants of the voice.
                try fc.run("mixer.addInsert", ["strip": "A2", "effect": "parametric_eq", "slot": 0])
                try fc.run("mixer.setInsert", ["strip": "A2", "slot": 0, "params": ["mid_on": true, "mid_freq": 2500, "mid_gain": -3, "mid_q": 0.8]])
            }
            try fc.run("sequence.applyAudioTransition", ["clip": clips.last!, "effect": "exponential_fade", "frames": min(45, plan.musicPieces.last!.frames / 2), "edge": "out"])
            if s.musicInInstagram {
                try fc.run("timeline.setTrack", ["track": "A2", "muted": true])
                warnings.append("Muzika je utišana u projektu. U Instagramu izaberi istu pesmu od \(clock(plan.musicStart)).")
            }
        }
        if s.sfx {
            let whoosh = plan.inserts.map { $0.start - 5 } + [plan.split, plan.cardStart < plan.frames ? plan.cardStart : nil].compactMap { $0 }.map { $0 - 5 }
            for (name, times, n) in [("prelaz", whoosh, 13), ("klik", head.isEmpty ? [] : [2], 3)] where !times.isEmpty {
                guard let item = (try fc.run("file.import", ["paths": [try SoundEffects.file(name, in: p.workFolder).path]])["items"] as? [Int])?.first else { continue }
                var free = 0
                for t in times.sorted() where t >= free && t + n <= plan.frames {
                    try fc.run("timeline.place", ["item": item, "track": "A4", "time": t * tick, "duration": n * tick, "video": false, "audio": true]); free = t + n
                }
            }
            try fc.run("timeline.setTrack", ["track": "A4", "volumeDb": -9])
        }
        try fc.run("mixer.addInsert", ["strip": "Mix", "effect": "hard_limiter", "slot": 0])
        try fc.run("mixer.setInsert", ["strip": "Mix", "slot": 0, "params": ["max": -1.0]])

        progress("Proveravam", 0.97)
        try check(fc, frames: plan.frames)
        try fc.run("file.saveAs", ["path": url.path])
        progress("Gotovo", 1)
        var r = Result(url: url, warnings: warnings, seconds: plan.seconds, shots: plan.talking ? plan.inserts.count : plan.shots.count)
        r.pins = plan.pins; r.covers = covers; r.letter = letter; r.silent = speechClips.isEmpty && (plan.music == nil || s.musicInInstagram)
        r.post = PostText.draft(words: plan.speech.words.map(\.text), settings: s, files: footage.map(\.name))
        return r
    }

    public static func clock(_ s: Double) -> String { String(format: "%d:%04.1f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60)) }

    static func gain(_ measured: Double?, to target: Double) -> Double {
        guard let m = measured else { return 0 }
        return max(-24, min(24, ((target - m) * 10).rounded() / 10))
    }

    /// Three different moments worth a cover, never the closing card.
    static func coverTimes(_ plan: ReelPlan) -> [Int] {
        if plan.talking {
            func calm(_ f: Int) -> Bool { !plan.inserts.contains { f >= $0.start - 2 && f <= $0.end + 2 } }
            let all = stride(from: 15, to: max(16, plan.cardStart - 5), by: 10).filter(calm)
            return all.count < 3 ? all : [all[0], all[all.count / 2], all[all.count - 1]]
        }
        let q = ShotPicker.scores(Array(Dictionary(plan.shots.map { ($0.asset.id, $0.asset) }) { a, _ in a }.values))
        var seen = Set<String>()
        return plan.shots.sorted { (q[$0.asset.id] ?? 0, -$0.start) > (q[$1.asset.id] ?? 0, -$1.start) }.filter { seen.insert($0.asset.id).inserted }.prefix(3).map { $0.start + $0.frames / 2 }
    }

    static func headline(_ t: String, _ m: TextMeter, wanted: Double = 88) -> ([String], Double) {
        let w = t.split(whereSeparator: \.isWhitespace).map(String.init), room = Double(Zones.top.width) - 2 * CaptionPlanner.outline
        for size in stride(from: wanted, through: 30, by: -2) {
            if m.width(w.joined(separator: " "), size: size) <= room { if size >= 62 || w.count < 3 { return ([w.joined(separator: " ")], size) } }
            guard size <= 72, w.count > 1 else { continue }
            let options = (1..<w.count).map { [w[..<$0].joined(separator: " "), w[$0...].joined(separator: " ")] }
                .filter { $0.allSatisfy { m.width($0, size: size) <= room } }
            if let b = options.min(by: { abs(m.width($0[0], size: size) - m.width($0[1], size: size)) < abs(m.width($1[0], size: size) - m.width($1[1], size: size)) }) { return (b, size) }
        }
        return ([t], 30)
    }

    /// The picture track must cover every frame, otherwise the reel flashes black.
    static func check(_ fc: FilmCraft, frames: Int) throws {
        guard let q = try fc.tool("sequence_inspect") as? [String: Any], let v = q["video"] as? [[String: Any]],
              let first = v.first?["items"] as? [[String: Any]] else { throw RilsError("Provera projekta nije uspela.") }
        var at = 0
        for c in first.sorted(by: { ($0["startFrame"] as? Int ?? 0) < ($1["startFrame"] as? Int ?? 0) }) {
            guard let s = c["startFrame"] as? Int, let n = c["durationFrames"] as? Int else { continue }
            guard s == at else { throw RilsError("Provera je našla rupu u slici na sličici \(at). Projekat nije sačuvan.") }
            at = s + n
        }
        guard at == frames else { throw RilsError("Slika traje \(at) sličica umesto \(frames). Projekat nije sačuvan.") }
    }

    static func nextVersion(in folder: URL, name: String) -> URL {
        var n = 1
        while true {
            let u = folder.appendingPathComponent("\(name)-v\(n).fcproj")
            if !FileManager.default.fileExists(atPath: u.path) { return u }
            n += 1
        }
    }

    /// FilmCraft reads neither HEIC nor very large photos quickly, so every photo becomes an upright JPEG.
    static func uprightCopy(_ a: MediaAsset, in work: URL) throws -> URL {
        let dir = work.appendingPathComponent("slike")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(a.url.lastPathComponent + ".jpg")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        guard let img = ImageAnalysis.loadUpright(a.url, maxSide: photoSide), ImageAnalysis.writeJPEG(img, to: out) else {
            throw RilsError("Slika \(a.url.lastPathComponent) ne može da se pročita.")
        }
        return out
    }
    static let photoSide = 3600
}
