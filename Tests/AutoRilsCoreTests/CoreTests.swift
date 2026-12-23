import XCTest
@testable import AutoRilsCore

final class CoreTests: XCTestCase {
    static let rate = 22050.0
    /// 120 BPM click track, first beat at 0.2 s, louder between 16 s and 40 s.
    static let song: [Float] = {
        var x = [Float](repeating: 0, count: Int(60 * rate))
        for k in 0..<119 {
            let t = 0.2 + Double(k) * 0.5, loud = t >= 16 && t < 40
            for i in 0..<Int(0.15 * rate) where Int(t * rate) + i < x.count {
                x[Int(t * rate) + i] += Float((loud ? 0.8 : 0.25) * (k % 4 == 0 ? 1 : 0.6) * exp(-25 * Double(i) / rate) * sin(2 * .pi * 60 * Double(i) / rate))
            }
        }
        return x
    }()
    static let beats = AudioAnalysis.beats(song, rate: rate)!

    func words(_ s: String, step: Double = 0.4) -> [SpokenWord] {
        s.split(separator: " ").enumerated().map { SpokenWord(text: String($1), start: Double($0) * step, end: Double($0) * step + step * 0.8) }
    }
    func asset(_ name: String, _ kind: MediaKind = .video, d: Double = 8, w: Double = 1080, h: Double = 1920) -> MediaAsset {
        var a = MediaAsset(url: URL(fileURLWithPath: "/x/\(name)"), kind: kind, role: .kadrovi, duration: kind == .photo ? 0 : d, width: w, height: h, hasAudio: false, created: .now)
        a.stats = [FrameStat(time: 1, luma: 110, clipped: 0, sharpness: 100, saturation: 0.3, neutralShare: 0.3, logRB: 0, logG: 0, eyes: nil, focusX: 0.5, motion: 2)]
        a.hash = UInt64(truncatingIfNeeded: name.hashValue)
        return a
    }

    func testEachLanguageHasItsSmallModel() {
        XCTAssertEqual(SpeechModel.pick("sr", large: false), .serbian)
        XCTAssertEqual(SpeechModel.pick("en", large: false), .english)
        XCTAssertEqual(SpeechModel.pick("sr", large: true), .large)
        XCTAssertEqual(SpeechModel.pick("en", large: true), .large)
    }

    func testSpeechIsRecognisedInParts() {
        let found = Transcriber.spoken("\nDetected 3 speech segments:\nSpeech segment 0: start = 285.00, end = 1433.00\nSpeech segment 1: start = 1463.00, end = 1606.00\nSpeech segment 2: start = 2176.00, end = 2707.00\n")
        XCTAssertEqual(found, [2.85...14.33, 14.63...16.06, 21.76...27.07])
        let p = Transcriber.air(Transcriber.parts(found), duration: 27.17)
        XCTAssertEqual(p.count, 2) // a breath does not split, a pause does
        XCTAssertEqual(p[0].lowerBound, 2.6, accuracy: 0.001); XCTAssertEqual(p[0].upperBound, 16.31, accuracy: 0.001)
        XCTAssertEqual(p[1].upperBound, 27.17, accuracy: 0.001) // never past the end of the recording
        XCTAssertEqual(Transcriber.parts([1...20, 20.3...35]).count, 2) // whisper hears at most 30 s at once
        XCTAssertEqual(Transcriber.parts([1...1.4, 3...8]).count, 1) // one short word stays with its sentence
        XCTAssertTrue(Transcriber.parts([]).isEmpty)
    }

    func testTempoAndBeatPositions() {
        let b = Self.beats
        XCTAssertEqual(b.bpm, 120, accuracy: 2)
        for t in b.times.dropFirst(2).dropLast(2) {
            let off = ((t - 0.2) / 0.5); XCTAssertLessThan(abs(off - off.rounded()) * 0.5, 0.04, "beat at \(t)")
        }
        let bar = (b.times[b.downbeat] - 0.2) / 2; XCTAssertLessThan(abs(bar - bar.rounded()), 0.05, "bar start")
    }
    func testStrongestPartIsTheChorus() {
        let s = AudioAnalysis.strongestStart(Self.beats, length: 20, songLength: 60)
        XCTAssertGreaterThan(s, 15); XCTAssertLessThan(s, 21)
    }
    func testMusicCutsLandOnBeatsForEveryTempo() {
        var shots: [Tempo: Int] = [:]
        for t in Tempo.allCases {
            var s = ReelSettings(); s.tempo = t
            let start = Self.beats.times[32]
            let c = Rhythm.cuts(total: 900, beats: Self.beats, musicStart: start, words: [], settings: s, seed: 1)
            XCTAssertEqual(c.first, 0); XCTAssertEqual(c.last, 900)
            XCTAssertEqual(c, Array(Set(c)).sorted())
            for f in c.dropFirst().dropLast() {
                let near = Self.beats.times.map { abs($0 - start - Double(f) / 30) }.min()!
                XCTAssertLessThan(near, 0.02, "\(t) frame \(f)")
            }
            for (a, b) in zip(c, c.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, 14); XCTAssertLessThanOrEqual(b - a, 230) }
            shots[t] = c.count
        }
        XCTAssertLessThan(shots[.mirno]!, shots[.opusteno]!); XCTAssertLessThan(shots[.opusteno]!, shots[.zivahno]!); XCTAssertLessThan(shots[.zivahno]!, shots[.brzo]!)
    }
    func testVoiceCutsPreferSentenceEnds() {
        var s = ReelSettings(); s.variation = 0; s.fastStart = false
        let w = words("Dobar dan svima ovde. Danas idemo na obalu mora. Tamo je mirno i lepo. Ponesite vodu i cipele.", step: 0.45)
        let c = Rhythm.cuts(total: 260, beats: nil, musicStart: 0, words: w, settings: s, seed: 1)
        let ends = w.indices.dropLast().filter { w[$0].text.hasSuffix(".") }.map { w[$0 + 1].start }
        for f in c.dropFirst().dropLast() { XCTAssertLessThan(ends.map { abs($0 - Double(f) / 30) }.min()!, 0.12) }
    }

    func testPausesAreShortenedAndCutWordsDisappear() {
        var w = [Word(text: "Prva", start: 1, end: 1.4, file: 0), Word(text: "ovaj", start: 1.5, end: 1.8, file: 0),
                 Word(text: "druga.", start: 2, end: 2.5, file: 0), Word(text: "Treća", start: 5, end: 5.5, file: 0)]
        let sil = [[0.0...1.0, 2.5...5.0, 5.5...7.0]]
        let full = SpeechEditor.cut(words: w, silences: sil, durations: [7], pause: 0.6)
        XCTAssertEqual(full.words[3].start - full.words[2].end, 0.6, accuracy: 0.05)
        XCTAssertEqual(full.seconds, 0.15 + 1.5 + 0.6 + 0.5 + 0.35, accuracy: 0.1)
        w[1].cut = true
        let less = SpeechEditor.cut(words: w, silences: sil, durations: [7], pause: 0.6)
        XCTAssertEqual(less.words.map(\.text), ["Prva", "druga.", "Treća"])
        XCTAssertLessThan(less.frames, full.frames)
        for (a, b) in zip(less.segments, less.segments.dropFirst()) { XCTAssertEqual(a.startFrame + a.frames, b.startFrame) }
    }
    func testEditedSentenceKeepsTimes() {
        let o = [Word(text: "Idemo", start: 0, end: 0.4, file: 0), Word(text: "na", start: 0.5, end: 0.6, file: 0), Word(text: "more", start: 0.7, end: 1.2, file: 0)]
        let n = SpeechEditor.retime(o, text: "Idemo danas na more!")
        XCTAssertEqual(n.map(\.text), ["Idemo", "danas", "na", "more!"]); XCTAssertEqual(n[3].start, 0.7)
        XCTAssertGreaterThanOrEqual(n[1].start, 0.4); XCTAssertLessThanOrEqual(n[1].end, 0.51)
        XCTAssertEqual(SpeechEditor.retime(o, text: "  "), o)
    }

    func testCaptionsStayInTheirZone() {
        let text = "Najneverovatnije iskustvo prestolonaslednikovica, zaista, imali smo juče popodne kada smo šetali pored obale i razgovarali o svemu. Đak uči ćirilicu!"
        for style in CaptionStyle.allCases { for talking in [true, false] {
            var s = ReelSettings(); s.captionStyle = style
            let w = words(text), q = CaptionPlanner.plan(w, settings: s, talking: talking, totalFrames: 400)
            let m = TextMeter(font: s.font, style: s.fontStyle), z = talking ? Zones.text : Zones.bottom
            XCTAssertEqual(q.flatMap { $0.lines.flatMap { $0 } }, Array(w.indices), "every word shown once, in order")
            for c in q {
                XCTAssertLessThanOrEqual(c.lines.count, style == .twoLines ? 2 : 1)
                for l in c.lines { XCTAssertLessThanOrEqual(m.width(l.map { w[$0].text }.joined(separator: " "), size: c.size), Double(z.width) + 12) }
                XCTAssertGreaterThanOrEqual(c.baseline - m.capHeight(c.size), Double(z.minY) - 2)
                XCTAssertLessThanOrEqual(c.baseline + Double(c.lines.count - 1) * m.lineHeight(c.size), Double(z.maxY) + 2)
                XCTAssertTrue(Zones.safe.contains(z))
            }
            for (a, b) in zip(q, q.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start) }
        } }
    }
    func testWordBeforeCommaJoinsTheNextThought() {
        var s = ReelSettings(); s.captionStyle = .phrase
        let w = words("three small habits, first, walk to the coast")
        let q = CaptionPlanner.plan(w, settings: s, talking: true, totalFrames: 200).map { $0.lines[0].map { w[$0].text }.joined(separator: " ") }
        XCTAssertEqual(q.first, "three small habits,"); XCTAssertTrue(q[1].hasPrefix("first, walk"))
    }

    func testKeywordsAndNumbers() {
        XCTAssertTrue(Keywords.matches("more", "moru")); XCTAssertTrue(Keywords.matches("planina", "planine")); XCTAssertTrue(Keywords.matches("coast", "coast"))
        XCTAssertFalse(Keywords.matches("more", "mora")); XCTAssertFalse(Keywords.matches("put", "puno")); XCTAssertFalse(Keywords.matches("sunce", "sumnja"))
        XCTAssertEqual(Planner.number("01 plaza"), 1); XCTAssertNil(Planner.number("20261112_1030")); XCTAssertEqual(Planner.number("7"), 7)
        XCTAssertEqual(Latin.fromCyrillic("Ђак учи Љубав"), "Đak uči Ljubav")
    }
    func testNumberedClipsComeFirstAndNamedClipsFollowTheVoice() throws {
        let pool = [asset("reka.mp4"), asset("2 most.mp4"), asset("1 start.mp4"), asset("suma.jpg", .photo), asset("more.mp4"), asset("kuca.mp4")]
        var warn: [String] = []
        let w = [SpokenWord(text: "pored", start: 9, end: 9.3), SpokenWord(text: "mora", start: 9.4, end: 9.8), SpokenWord(text: "moru", start: 12.4, end: 12.9)]
        let shots = try Planner.fullFrame(cuts: [0, 90, 180, 270, 360, 450], pool: pool, words: w, warnings: &warn)
        XCTAssertEqual(shots[0].asset.name, "1 start"); XCTAssertEqual(shots[1].asset.name, "2 most"); XCTAssertEqual(shots[3].asset.name, "more")
        XCTAssertTrue(warn.isEmpty, "\(warn)")
        XCTAssertEqual(Set(shots.map(\.asset.name)).count, 5)
    }
    func testSeaIsANounOnlyAfterAPreposition() {
        let sea = asset("more.mp4")
        XCTAssertEqual(Planner.match(sea, words("on mora da ide")).count, 0)
        XCTAssertEqual(Planner.match(sea, words("šetamo pored mora danas")).count, 1)
    }
    func testShortClipsStillFillEveryFrame() throws {
        var warn: [String] = []
        let shots = try Planner.fullFrame(cuts: [0, 150, 300], pool: [asset("a.mp4", d: 1.5), asset("b.mp4", d: 2)], words: [], warnings: &warn)
        var at = 0
        for s in shots { XCTAssertEqual(s.start, at); at = s.end; XCTAssertLessThanOrEqual(s.sourceIn + Double(s.frames) / 30, s.asset.duration + 0.01) }
        XCTAssertEqual(at, 300); XCTAssertFalse(warn.isEmpty)
    }

    func testCoverFillsAndEyesMoveIntoTheZone() {
        for (w, h) in [(1920.0, 1080.0), (1080.0, 1920.0), (3000.0, 3000.0), (720.0, 1600.0)] { for f in [0.0, 0.3, 1.0] {
            let p = ReelBuilder.cover(asset("a", w: w, h: h), focusX: f), sw = w * p.scale / 100, sh = h * p.scale / 100
            XCTAssertLessThanOrEqual(p.x - sw / 2, 0.01); XCTAssertGreaterThanOrEqual(p.x + sw / 2, 1079.99); XCTAssertGreaterThanOrEqual(sh, 1919.99)
        } }
        var a = asset("k"); a.role = .kamera; a.stats[0].eyes = CGPoint(x: 0.55, y: 0.40)
        let (p, ok) = ReelBuilder.eyes(a); XCTAssertTrue(ok); XCTAssertLessThanOrEqual(p.scale, 120.01)
        XCTAssertLessThanOrEqual(p.y - 960 * p.scale / 100, 0.01); XCTAssertGreaterThanOrEqual(p.y + 960 * p.scale / 100, 1919.99)
        a.stats[0].eyes = CGPoint(x: 0.5, y: 0.8); XCTAssertFalse(ReelBuilder.eyes(a).1)
    }
    func testWhiteBalanceIsGentle() {
        var warm = asset("w"); warm.stats[0].logRB = 0.15
        let f = ColorPlanner.fix(for: warm, groupLuma: 110, whiteBalance: true, exposure: true)
        XCTAssertLessThan(f.temperature, -15); XCTAssertGreaterThanOrEqual(f.temperature, -30)
        var sunset = warm; sunset.stats[0].saturation = 0.6
        XCTAssertGreaterThan(ColorPlanner.fix(for: sunset, groupLuma: 110, whiteBalance: true, exposure: true).temperature, f.temperature / 2)
        XCTAssertTrue(ColorPlanner.fix(for: warm, groupLuma: 110, whiteBalance: false, exposure: true).isIdentity)
    }
    func testSpeechOverThreeMinutesIsRefused() throws {
        var v = asset("glas.wav", .audio, d: 200); v.role = .glas; v.hasAudio = true
        var p = ReelProject(folder: URL(fileURLWithPath: "/x"), profile: Profile.defaults[0])
        p.words = (0..<480).map { Word(text: "reč\($0)", start: Double($0) * 0.4, end: Double($0) * 0.4 + 0.35, file: 0) }; p.transcribedFiles = ["glas.wav"]
        XCTAssertThrowsError(try Planner.plan(assets: [v, asset("a.mp4")], project: p, silences: [[]], beats: nil)) { XCTAssertTrue($0.localizedDescription.contains("180")) }
    }

    // MARK: version 0.2

    func speechLike(_ seconds: Double) -> [Float] {
        var rng = Seeded(3), x = [Float](), on = true
        while Double(x.count) < seconds * 16000 {
            let n = Int(Double.random(in: 0.08...0.35, using: &rng) * 16000), f = Double.random(in: 110...240, using: &rng)
            x += (0..<n).map { i in on ? Float(0.3 * sin(2 * .pi * f * Double(i) / 16000)) + Float.random(in: -0.05...0.05, using: &rng) : Float.random(in: -0.002...0.002, using: &rng) }
            on.toggle()
        }
        return x
    }
    func testMicrophoneIsAlignedInBothDirections() {
        let clean = speechLike(14)
        var rng = Seeded(9)
        let camera = clean.map { $0 * 0.2 + Float.random(in: -0.02...0.02, using: &rng) }
        let early = [Float](repeating: 0, count: 37920) + clean                       // mic started 2.37 s earlier
        let a = SpeechSound.align(camera, early)!
        XCTAssertEqual(a.offset, 2.37, accuracy: 0.005); XCTAssertGreaterThan(a.score, 0.6)
        let late = Array(clean[24000...])                                              // mic started 1.5 s later
        XCTAssertEqual(SpeechSound.align(camera, late)!.offset, -1.5, accuracy: 0.005)
        let other = Array(speechLike(40)[400_000...])
        XCTAssertLessThan(SpeechSound.align(camera, other)?.score ?? 0, 0.45, "a different recording must not match")
    }
    func testOldSettingsFilesStillOpen() throws {
        let s = try JSONDecoder().decode(ReelSettings.self, from: Data(#"{"language":"en","tempo":"brzo"}"#.utf8))
        XCTAssertEqual(s.language, "en"); XCTAssertEqual(s.tempo, .brzo); XCTAssertEqual(s.endText, "Prati za još"); XCTAssertTrue(s.punchIn)
        var p = ReelProject(folder: URL(fileURLWithPath: "/x"), profile: Profile.defaults[1]); p.pins = [Pin(start: 0, frames: 30, file: "/x/a", sourceIn: nil)]
        XCTAssertEqual(try JSONDecoder().decode(ReelProject.self, from: JSONEncoder().encode(p)).pins, p.pins)
    }
    func plan(_ change: (inout ReelProject) -> Void, variant: Int = 0, assets: [MediaAsset]? = nil) throws -> ReelPlan {
        var p = ReelProject(folder: URL(fileURLWithPath: "/x"), profile: Profile.defaults[0]); p.settings.lengthWithoutVoice = 20
        change(&p)
        var song = asset("song.wav", .audio, d: 60); song.role = .muzika
        return try Planner.plan(assets: (assets ?? (1...12).map { asset("k\($0)x.mp4") }) + [song], project: p, silences: [], beats: Self.beats, variant: variant)
    }
    func testReplacedShotChangesOnlyThatShot() throws {
        let first = try plan { _ in }
        var pins = first.pins
        let other = "/x/k5x.mp4", i = 2; XCTAssertNotEqual(pins[i].file, other)
        pins[i].file = other; pins[i].sourceIn = nil
        let next = try plan { $0.pins = pins }
        XCTAssertEqual(next.pins[i].file, other)
        for k in pins.indices where k != i { XCTAssertEqual(next.pins[k], first.pins[k]) }
        let fromB = try plan({ $0.pins = first.pins; $0.pinVariant = 0 }, variant: 1)
        XCTAssertNotEqual(fromB.pins, first.pins, "pins of take A must not leak into take B")
        let faster = try plan { $0.pins = pins; $0.settings.tempo = .brzo }
        XCTAssertFalse(faster.warnings.isEmpty); XCTAssertGreaterThan(faster.shots.count, first.shots.count)
    }
    func testVersionsDifferAndCoverEveryFrame() throws {
        let v = try (0..<3).map { try plan({ _ in }, variant: $0) }
        XCTAssertGreaterThan(v[1].shots.count, v[0].shots.count)
        XCTAssertGreaterThan(Set(v.map { $0.shots[0].asset.id }).count, 1)
        for p in v { var at = 0; for s in p.shots { XCTAssertEqual(s.start, at); at = s.end }; XCTAssertEqual(at, p.cardStart) }
    }
    func testClosingCardFitsInsideTheLimit() throws {
        let p = try plan { $0.settings.endCard = true; $0.settings.lengthWithoutVoice = 180 }
        XCTAssertLessThanOrEqual(p.seconds, 180); XCTAssertGreaterThan(p.frames - p.cardStart, 60); XCTAssertLessThan(p.frames - p.cardStart, 95)
        XCTAssertEqual(p.shots.last?.end, p.cardStart); XCTAssertNotNil(p.cardAsset)
        XCTAssertEqual(p.musicPieces.map(\.frames).reduce(0, +), p.frames)
    }
    func testBeforeAndAfterKeepTheirSides() throws {
        let a = [asset("pre/a.mp4"), asset("pre/b.mp4"), asset("posle/c.mp4"), asset("posle/d.mp4")]
        let p = try plan({ Template.prePosle.apply(to: &$0.settings) }, assets: a), m = try XCTUnwrap(p.split)
        for s in p.shots { XCTAssertEqual(s.asset.side, s.start < m ? "pre" : "posle") }
        XCTAssertThrowsError(try plan({ $0.settings.beforeAfter = true }, assets: [asset("a.mp4")]))
    }
    func testTravelTemplateFollowsTheOrderOfFilming() throws {
        let a = (0..<30).map { i -> MediaAsset in var x = asset("f\(29 - i)z.mp4"); x.created = Date(timeIntervalSince1970: Double(i) * 60); return x }
        let p = try plan({ Template.putopis.apply(to: &$0.settings) }, assets: a.shuffled())
        let d = p.shots.map(\.asset.created); XCTAssertEqual(d, d.sorted())
    }
    func testRecentFootageWaits() throws {
        let pool = (1...10).map { asset("k\($0)x.mp4") }, old = Set(pool.prefix(5).map(\.fingerprint))
        var w: [String] = []
        let s = try Planner.fullFrame(cuts: [0, 60, 120, 180, 240, 300], pool: pool, words: [], warnings: &w, recent: old)
        XCTAssertTrue(s.allSatisfy { !old.contains($0.asset.fingerprint) })
    }
    func testPostTextIsShortAndTagged() {
        var s = ReelSettings(); s.endText = "Prati za još"
        let t = PostText.draft(words: "Dobar dan svima. Danas šetamo pored mora i gledamo talase. Najlepše je kada sunce zalazi iznad planine.".split(separator: " ").map(String.init), settings: s, files: ["01 more", "planina"])
        XCTAssertTrue(t.contains("Prati za još")); XCTAssertTrue(t.contains("#more #planina")); XCTAssertFalse(t.contains("#setamo"))
    }
    func testCoverTitleUsesEvenLines() {
        let m = TextMeter(font: "Helvetica Neue", style: "Bold"), (l, size) = Cover.wrap("Tri dana na obali", m)
        XCTAssertEqual(l, ["Tri dana", "na obali"]); XCTAssertEqual(size, 128)
    }
    func testParentFolderAddsEveryReel() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        for d in ["prvi/kadrovi", "drugi/glas", "drugi/muzika", "kamera/kadrovi", "beleske"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        XCTAssertEqual(MediaScanner.reels(in: root).map(\.lastPathComponent), ["drugi", "kamera", "prvi"])
        XCTAssertEqual(MediaScanner.reels(in: root.appendingPathComponent("drugi")).map(\.lastPathComponent), ["drugi"])
        XCTAssertEqual(MediaScanner.reels(in: root.appendingPathComponent("beleske")).map(\.lastPathComponent), ["beleske"])
    }
    func testNewerVersionIsRecognised() {
        XCTAssertTrue(Release.isNewer("0.10.0", than: "0.9.1")); XCTAssertTrue(Release.isNewer("1.0", than: "0.9.9"))
        XCTAssertFalse(Release.isNewer("0.3.0", than: "0.3.0")); XCTAssertFalse(Release.isNewer("1.2", than: "1.2.0")); XCTAssertFalse(Release.isNewer("0.2.9", than: "0.3.0"))
    }
    func testTutorialPagesAreComplete() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let steps = TutorialStep.parse(try String(contentsOf: root.appendingPathComponent("TUTORIJAL.md"), encoding: .utf8))
        XCTAssertEqual(steps.count, 10)
        for (i, s) in steps.enumerated() {
            XCTAssertTrue(s.title.hasPrefix("\(i + 1). ")); XCTAssertFalse(s.lines.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(try XCTUnwrap(s.image)).path), s.title)
        }
    }
    func testNewReelMakesAllFoldersAndNeverTouchesAnOldOne() throws {
        let fm = FileManager.default, place = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: place) }
        let u = try MediaScanner.createReel(named: "  Šetnja 12/2026: more ", in: place)
        XCTAssertEqual(u.lastPathComponent, "Šetnja 12-2026- more")
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: u.path)), ["glas", "muzika", "kamera", "kadrovi", "logo"])
        XCTAssertEqual(MediaScanner.reels(in: u).map(\.lastPathComponent), [u.lastPathComponent])
        try Data("x".utf8).write(to: u.appendingPathComponent("kadrovi/a.mp4"))
        XCTAssertThrowsError(try MediaScanner.createReel(named: "Šetnja 12/2026: more", in: place))
        XCTAssertTrue(fm.fileExists(atPath: u.appendingPathComponent("kadrovi/a.mp4").path))
        for bad in ["", "   ", "..", "."] { XCTAssertThrowsError(try MediaScanner.createReel(named: bad, in: place), bad) }
    }
    func testAddedAndGrowingFilesAreNoticed() throws {
        let fm = FileManager.default, place = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: place) }
        let u = try MediaScanner.createReel(named: "a", in: place), f = u.appendingPathComponent("kadrovi/x.mp4")
        let empty = MediaScanner.signature(of: u); XCTAssertEqual(empty, "")
        try Data(count: 10).write(to: f); let small = MediaScanner.signature(of: u)
        try Data(count: 20).write(to: f); let big = MediaScanner.signature(of: u)
        XCTAssertNotEqual(small, empty); XCTAssertNotEqual(small, big); XCTAssertEqual(big, MediaScanner.signature(of: u))
        try fm.createDirectory(at: u.appendingPathComponent("auto-rils"), withIntermediateDirectories: true); try Data(count: 5).write(to: u.appendingPathComponent("auto-rils/rils.json"))
        XCTAssertEqual(big, MediaScanner.signature(of: u), "the app's own files must not trigger a new scan")
    }
}
