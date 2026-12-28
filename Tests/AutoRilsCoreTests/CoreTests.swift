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
    /// Words 0.3 s apart, "|" is a pause of 0.6 s and "/" is the next recording. Returns the text that stays in the reel.
    func spoken(_ text: String) -> [Word] {
        var out: [Word] = [], t = 0.0, file = 0
        for x in text.split(separator: " ").map(String.init) {
            if x == "|" { t += 0.6 } else if x == "/" { file += 1; t = 0 } else { out.append(Word(text: x, start: t, end: t + 0.28, file: file)); t += 0.3 }
        }
        return out
    }
    func kept(_ text: String, _ language: String = "sr") -> String {
        var w = spoken(text); SpeechEditor.suggest(&w, language: language)
        for x in w where x.cut { XCTAssertEqual(x.hint, SpeechEditor.attempt) }
        return w.filter { !$0.cut }.map(\.text).joined(separator: " ")
    }
    func testOnlyTheLastAttemptStays() {
        for (said, good) in [
            // broken off, then from the beginning
            ("Zdravo svima. | Danas idemo na | Danas idemo na more.", "Zdravo svima. Danas idemo na more."),
            // broken off in the middle of a word
            ("Danas vam pokazujem najle- | Danas vam pokazujem najlepšu plažu.", "Danas vam pokazujem najlepšu plažu."),
            // three attempts, each a different length
            ("Obično se uvek čuje zvuk | Obično se | Obično se uvek čuje zvuk turista.", "Obično se uvek čuje zvuk turista."),
            // only a few words
            ("Ovo je najbolji način da naučite | da naučite engleski jezik.", "Ovo je najbolji način da naučite engleski jezik."),
            // a corrected word
            ("Radimo svakog dana od ponedeljka do pet. | Radimo svakog dana od utorka do pet. Dođite.", "Radimo svakog dana od utorka do pet. Dođite."),
            ("Karta za ulaz košta dvadeset evra. | Karta za ulaz košta trideset evra.", "Karta za ulaz košta trideset evra."),
            // the new attempt goes on with other words
            ("Do plaže se stiže za deset. | Do plaže se stiže peške za petnaest minuta.", "Do plaže se stiže peške za petnaest minuta."),
            // a filler or an apology in between
            ("Prvo vam treba dobar | hm | izvinite | Prvo vam treba dobar par cipela.", "Prvo vam treba dobar par cipela."),
            ("Radimo do pet, izvini, do šest.", "Radimo do šest."),
            // written down a little differently
            ("Priča o zvuku i svetlu je poput knjige sa slikama. | Priča o zvuku i svetlo je poput knjige sa slikama.", "Priča o zvuku i svetlo je poput knjige sa slikama."),
            // in the next recording
            ("Zdravo svima. Danas idemo na / Danas idemo na more.", "Zdravo svima. Danas idemo na more."),
            // two sentences again
            ("Ovo je moj grad. Ovde sam rođena. | Ovo je moj grad. Ovde sam rođena i ovde živim.", "Ovo je moj grad. Ovde sam rođena i ovde živim."),
            // a whole long sentence, after another one that has a similar word
            ("Posetite hram, mesto poznato širom sveta po ukazanjima. | Italijanski je takođe svakodnevni jezik koji koristi većina onih koji rade u državi, dok se latinski često koristi u obredima. | Italijanski je takođe svakodnevni jezik koji koristi većina onih koji rade u državi, dok se latinski često koristi u obredima.",
             "Posetite hram, mesto poznato širom sveta po ukazanjima. Italijanski je takođe svakodnevni jezik koji koristi većina onih koji rade u državi, dok se latinski često koristi u obredima."),
            // a slip on one word
            ("Idemo na na more.", "Idemo na more."),
        ] { XCTAssertEqual(kept(said), good) }
        XCTAssertEqual(kept("My brother makes the... | My sister makes the best coffee in town.", "en"), "My sister makes the best coffee in town.")
        XCTAssertEqual(kept("The first thing you need is a | um, sorry. | The first thing you need is a good pair of shoes.", "en"), "The first thing you need is a good pair of shoes.")
        XCTAssertEqual(kept("We open every day at nine. | Let me start again. | We open every day at ten.", "en"), "We open every day at ten.")
    }
    func testWhatIsRepeatedOnPurposeStays() {
        for said in ["Polako, polako, idemo uz brdo.", "Ne, ne, to nije istina.", "Možeš da plivaš u moru. Možeš da šetaš po plaži. Možeš da spavaš na suncu.",
                     "Ovo nije hotel. Ovo je dom.", "U ponedeljak radimo do pet. U utorak radimo do šest.", "Jedan ide levo, jedan ide desno.", "Da li je skupo? Ne. Da li je lepo? Da.",
                     "Volim ovo mesto zbog ljudi. Volim ovo mesto zbog hrane.", "Ako želiš mir, idi na selo. Ako želiš gužvu, idi u grad.", "Sve je više i više i više turista.",
                     "Kafa košta dva evra. Čaj košta dva evra.", "Dan za danom, korak po korak, idemo dalje.",
                     "Prvo pijemo kafu na trgu. Onda pijemo sok na trgu.", "Neki vole more, neki vole planinu, neki vole grad.", "Jutro je mirno. Veče je mirno. Noć je mirna.",
                     "Prvi dan smo u Hanoju. Drugi dan smo u Hueu. Treći dan smo u Da Nangu.", "To je to. To je sve što imam.", "Kuće pravimo od biljaka i odeću pravimo od biljaka.", "Tako se budi energija (energija prosvetljenja) u telu.", "Što više učiš, to više znaš."] { XCTAssertEqual(kept(said), said) }
        for said in ["It is very very beautiful here.", "We met again and again and again.", "You can swim in the sea. You can walk in the hills. You can sleep in the sun.",
                     "I love this place because of the people. I love this place because of the food.", "If you want to swim, go to the beach. If you want to walk, go to the hills."] { XCTAssertEqual(kept(said, "en"), said) }
        var w = spoken("I love this place because of the people. I love this place because of the food."); SpeechEditor.suggest(&w, language: "en")
        XCTAssertEqual(w.filter { $0.hint == SpeechEditor.maybeAttempt }.count, 8, "a doubtful one is only suggested")
    }
    func testMisspelledAttemptIsPointedOut() {
        func marked(_ text: String) -> String { var w = spoken(text); SpeechEditor.suggest(&w, language: "sr"); XCTAssertFalse(w.contains(where: \.cut)); return w.filter { $0.hint == SpeechEditor.maybeAttempt }.map(\.text).joined(separator: " ") }
        XCTAssertEqual(marked("Posetite staro svetilište našeg ospefa time hram. Te naše gospefa time hram, poznato svuda."), "našeg ospefa time hram. Te")
        XCTAssertEqual(marked("Ako želite blizu, morat ćete da dođete rano da biste. Moraćete dođeti rano da biste dobili mesto."), "morat ćete da dođete rano da biste.")
        for text in ["Možeš da plivaš u moru. Možeš da šetaš po plaži. Možeš da spavaš na suncu.", "Prvo pijemo kafu na trgu. Onda idemo na more.", "Ovo nije hotel. Ovo je dom."] { XCTAssertEqual(marked(text), "") }
    }
    func testNothingOfTheCutAttemptIsHeard() {
        // A pause, the attempt, a sound without words, a pause, the good one.
        var w = [Word(text: "Prva.", start: 1, end: 1.5, file: 0), Word(text: "Danas", start: 2.5, end: 3, file: 0), Word(text: "Danas", start: 5.2, end: 5.5, file: 0), Word(text: "idemo.", start: 5.5, end: 6, file: 0)]
        w[1].cut = true
        let r = SpeechEditor.cut(words: w, silences: [[0.0...1.0, 1.5...2.5, 3.0...3.4, 4.0...5.0, 6.0...7.0]], durations: [7], pause: 0.6)
        XCTAssertEqual(r.words.map(\.text), ["Prva.", "Danas", "idemo."])
        for s in r.segments { let a = s.sourceIn, b = a + Double(s.frames) / 30; XCTAssertTrue(b <= 2.52 || a >= 3.98, "\(a)-\(b)") }
        XCTAssertTrue(r.segments.contains { $0.sourceIn <= 5.0 }, "a word timed late does not lose its beginning")
        XCTAssertEqual(r.words[1].start - r.words[0].end, 0.8, accuracy: 0.05) // the pause of 0.6 s and the 0.2 s of late timing
    }
    func testVoiceWithoutTextIsMarked() {
        func voice(_ a: Double, _ b: Double, _ file: Int = 0) -> Word { Word(text: "", start: a, end: b, file: file) }
        var said = [Word(text: "Prva.", start: 1, end: 3.4, file: 0), Word(text: "Druga.", start: 5, end: 5.5, file: 0)]
        let w = SpeechEditor.mark([voice(0.1, 0.8), voice(2, 4), voice(6, 7), voice(1, 2, 1)], in: said)
        XCTAssertEqual(w.map(\.text), ["", "Prva.", "", "Druga.", "", ""])
        XCTAssertEqual(w.map(\.cut), [true, false, false, false, true, true], "outside the first and last word it is not in the reel anyway")
        XCTAssertEqual(w[1].end, 2, "a word does not reach into the marked voice")
        func cut(_ w: [Word]) -> SpeechCut { SpeechEditor.cut(words: w, silences: [[0.8...1, 1.5...2, 4...5], []], durations: [8, 3], pause: 0.6) }
        XCTAssertEqual(cut(w).words.map(\.text), ["Prva.", "Druga."], "an empty word never becomes a caption")
        XCTAssertTrue(cut(w).segments.contains { $0.sourceIn < 3 && $0.sourceIn + Double($0.frames) / 30 > 3 }, "the voice stays until the user decides")
        var gone = w; gone[2].cut = true
        for s in cut(gone).segments { XCTAssertTrue(s.sourceIn + Double(s.frames) / 30 <= 2.05 || s.sourceIn >= 3.95) }
        let one = SpeechEditor.retime([w[2]], text: "Ovde"), two = SpeechEditor.retime([w[2]], text: "Ovde piše")
        XCTAssertEqual(one.map(\.text), ["Ovde"]); XCTAssertEqual(two.map(\.text), ["Ovde", "piše"])
        XCTAssertTrue((one + two).allSatisfy { $0.hint == nil && !$0.cut && $0.start >= 2 && $0.end <= 4 })
        said[0].cut = true; said[0].hint = SpeechEditor.attempt
        XCTAssertEqual(SpeechEditor.mark([voice(2, 4)], in: said).count, 2, "the sound after a cut attempt goes away with it")
    }
    func testMissedVoiceIsHeardAgain() {
        let w = [Word(text: "Obično", start: 1, end: 1.5, file: 0), Word(text: "zvuk", start: 6, end: 6.4, file: 0)]
        let quiet = [2.0...2.5, 4.5...5.0], h = Transcriber.holes(w, in: 1...7, voice: [1.0...2.0, 2.5...4.5, 5.0...6.4], quiet: quiet)
        XCTAssertEqual(h.count, 1); XCTAssertEqual(h[0].lowerBound, 1.73, accuracy: 0.01); XCTAssertEqual(h[0].upperBound, 5.9, accuracy: 0.01)
        XCTAssertEqual(Transcriber.split(1...7, at: h, quiet: quiet) { _ in 0 }, [1.0...2.0, 2.5...4.5, 5.0...7.0])
        XCTAssertEqual(Transcriber.split(1...7, at: h, quiet: []) { abs($0 - 1.8) }.count, 2, "without a pause it cuts at the quietest moment")
        XCTAssertEqual(Transcriber.split(1...7, at: [], quiet: quiet) { _ in 0 }, [1...7])
        XCTAssertTrue(Transcriber.holes([w[0]], in: 1...1.6, voice: [1.0...1.6], quiet: []).isEmpty)
    }
    func testManyShortProgramsAllEnd() async throws {
        try await withThrowingTaskGroup(of: Void.self) { g in
            for _ in 0..<200 { g.addTask { let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/echo"); p.arguments = ["ok"]; p.standardOutput = out
                let d = try await p.finish(reading: out); XCTAssertEqual(String(decoding: d, as: UTF8.self), "ok\n"); XCTAssertEqual(p.terminationStatus, 0) } }
            try await g.waitForAll()
        }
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
    func testFullStopInsideASentenceDoesNotEndIt() {
        for (w, next, ends) in [("20.", "veku", false), ("20.", "Dođite", true), ("npr.", "more", false), ("U.N.", "expert", false), ("more.", "idemo", true), ("more...", "idemo", true), ("more?", "da", true), ("more", "je", false)] {
            XCTAssertEqual(w.closes(before: next), ends, "\(w) \(next)")
        }
        XCTAssertTrue("20.".closes(before: nil)); XCTAssertTrue("more,".closes(".,", before: "a"))
        for style in CaptionStyle.allCases {
            var s = ReelSettings(); s.captionStyle = style
            let w = words("Istraživanja u 20. veku. Dva oblika."), q = CaptionPlanner.plan(w, settings: s, talking: true, totalFrames: 400)
            XCTAssertTrue(q.contains { $0.lines.joined().contains(2) && $0.lines.joined().contains(3) }, "\(style): 20. and veku stay together")
            XCTAssertEqual(CaptionPlanner.display(w, 2, phrase: true), "20."); XCTAssertEqual(CaptionPlanner.display(w, 3, phrase: true), "veku")
        }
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

    // MARK: Room on the disk

    /// A reel folder in a temporary place: paths with their contents, older first.
    func reelFolder(_ files: [(String, String)]) throws -> URL {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("rils-proba-\(UUID().uuidString)/Moj čas")
        for (i, (path, text)) in files.enumerated() {
            let u = f.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * 60)], ofItemAtPath: u.path)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
        return f
    }
    func project(_ names: String...) -> String { #"{"media":["# + names.map { "{\"path\":\"/stari/Moj čas/\($0)\"}" }.joined(separator: ",") + "]}" }
    func paths(_ i: [ReelStorage.Item]) -> [String] { i.map(\.path).sorted() }

    func testSkillReelKeepsWhatTheLastVersionUses() throws {
        let cut = { (n: String) in "{\"file\":\"/stari/Moj čas/kadrovi/\(n)\",\"path\":\"/Snimci/\(n)\"}" }
        let f = try reelFolder([
            ("auto-rils/rils.json", "{}"), ("auto-rils/isecci.json", "[\(cut("staro.mp4")),\(cut("šetnja.mp4"))]"),
            ("kadrovi/staro.mp4", "11"), ("kadrovi/šetnja.mp4", "22"), ("kadrovi/moj original.mp4", "33"), ("glas/glas.wav", "44"), ("glas-original/glas.wav", "44"), ("muzika/pesma.mp3", "55"),
            ("dorada/titl-v1.mov", "66"), ("dorada/titl.mov", "77"), ("dorada/beleske.json", "{}"), ("kadrovi.txt", "x"),
            ("auto-rils/R-v1.fcproj", project("kadrovi/staro.mp4")), ("auto-rils/izvoz/R-v1.mp4", "1"), ("auto-rils/pregledi/R-v1-pregled.mp4", "1"), ("auto-rils/naslovne/R-v1-1.jpg", "1"),
            ("auto-rils/R-v2.fcproj", project("kadrovi/šetnja.mp4", "dorada/titl.mov", "glas/glas.wav")), ("auto-rils/izvoz/R-v2.mp4", "2"), ("auto-rils/pregledi/R-v2-pregled.mp4", "2"), ("auto-rils/naslovne/R-v2-1.jpg", "2"), ("auto-rils/pregledi/R-v2 kadrovi 1.jpg", "2")])
        let s = try ReelStorage.measure(f)
        XCTAssertEqual(s.video?.lastPathComponent, "R-v2.mp4")
        XCTAssertEqual(paths(s.extra), ["auto-rils/izvoz/R-v1.mp4", "auto-rils/naslovne/R-v1-1.jpg", "auto-rils/pregledi/R-v1-pregled.mp4", "auto-rils/pregledi/R-v2 kadrovi 1.jpg", "dorada/titl-v1.mov", "kadrovi/staro.mp4"])
        XCTAssertEqual(paths(s.working).map(\.precomposedStringWithCanonicalMapping), ["auto-rils/pregledi/R-v2-pregled.mp4", "dorada/titl.mov", "kadrovi/šetnja.mp4"])

        // A failed Trash puts everything back.
        let before = try FileManager.default.subpathsOfDirectory(atPath: f.path).sorted()
        XCTAssertThrowsError(try s.clean(.extra) { _ in throw RilsError("nema") })
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: f.path).sorted(), before)

        var bin: [String] = []
        try s.clean(.extra) { bin = try FileManager.default.subpathsOfDirectory(atPath: $0.path); try FileManager.default.removeItem(at: $0) }
        XCTAssertTrue(bin.contains("kadrovi/staro.mp4"))
        XCTAssertTrue(try ReelStorage.measure(f).extra.isEmpty)
        XCTAssertFalse(ReelStorage.onlyVideo(f))
        try ReelStorage.measure(f).clean(.videoOnly) { try FileManager.default.removeItem(at: $0) }
        for p in ["kadrovi/moj original.mp4", "glas/glas.wav", "glas-original/glas.wav", "muzika/pesma.mp3", "kadrovi.txt", "dorada/beleske.json", "auto-rils/izvoz/R-v2.mp4", "auto-rils/R-v1.fcproj", "auto-rils/naslovne/R-v2-1.jpg"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: f.appendingPathComponent(p).path), p)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.appendingPathComponent("kadrovi/šetnja.mp4").path))
        XCTAssertTrue(ReelStorage.onlyVideo(f))
        XCTAssertEqual(Set(ReelStorage.record(f)!.fajlovi.map(\.ime)).count, 9)
    }

    func testApprovedAndLastVideoBothStay() throws {
        let f = try reelFolder([("auto-rils/rils.json", "{}"), ("auto-rils/gotovo.json", #"{"video":"R-v1.mp4"}"#), ("auto-rils/izvoz/R-v0.mp4", "0"), ("auto-rils/izvoz/R-v1.mp4", "1"), ("auto-rils/izvoz/R-v2.mp4", "2")])
        XCTAssertEqual(paths(try ReelStorage.measure(f).extra), ["auto-rils/izvoz/R-v0.mp4"])
    }

    func testFootageOfAReelMadeHereIsNeverExtra() throws {
        let files = [("auto-rils/rils.json", "{}"), ("kadrovi/more.mp4", "1"), ("dorada/moje.mp4", "1"), ("kamera/ja.mov", "1"), ("logo/l.png", "1"), ("plaza.mov", "1"), ("auto-rils/R-v1.fcproj", project("kadrovi/more.mp4")), ("auto-rils/pregledi/R-v1-pregled.mp4", "1")]
        let open = try reelFolder(files)
        XCTAssertNil(try ReelStorage.measure(open).video)
        XCTAssertTrue(try ReelStorage.measure(open).items(.videoOnly).isEmpty) // not exported yet: nothing may go
        let s = try ReelStorage.measure(try reelFolder(files + [("auto-rils/moj rils.mp4", "1")]))
        XCTAssertEqual(paths(s.items(.videoOnly)), ["auto-rils/pregledi/R-v1-pregled.mp4"])
    }

    /// A reel inside a Rils environment, with the approved video in "Gotovi videi" and another reel next to it.
    func environment(_ reel: [(String, String)]) throws -> (base: URL, reel: URL) {
        let f = try reelFolder(reel.map { ("Claude-AI/Rilsovi/R/" + $0.0, $0.1) } + [("rils-disk", ""), ("Claude-AI/Gotovi videi/R-v1.mp4", "video"), ("Claude-AI/Gotovi videi/R-v1-opis.txt", "o"), ("Claude-AI/Gotovi videi/Drugi-v1.mp4", "video"), ("Claude-AI/Rilsovi/Drugi/auto-rils/rils.json", "{}")])
        return (f, f.appendingPathComponent("Claude-AI/Rilsovi/R"))
    }
    func left(_ u: URL) throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: u.path).filter { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: u.appendingPathComponent($0).path, isDirectory: &d) && !d.boolValue }.sorted() }

    func testDeleteAllTakesTheReelAndItsFinishedVideo() throws {
        let (base, r) = try environment([("auto-rils/rils.json", "{}"), ("auto-rils/isecci.json", #"[{"file":"/x/kadrovi/a.mp4","path":"/S/a.mp4"}]"#), ("kadrovi/a.mp4", "1"), ("glas/g.wav", "1"), ("tekst.txt", "t"), ("auto-rils/R-v1.fcproj", project("kadrovi/a.mp4")), ("auto-rils/izvoz/R-v1.mp4", "video")])
        let s = try ReelStorage.measure(r), before = try left(base)
        XCTAssertTrue(s.originals.isEmpty) // footage was cut from files elsewhere
        XCTAssertEqual(s.finished.map(\.lastPathComponent).sorted(), ["R-v1-opis.txt", "R-v1.mp4"])
        XCTAssertThrowsError(try s.deleteAll(keepOriginals: true) { _ in throw RilsError("nema") })
        XCTAssertEqual(try left(base), before)
        try s.deleteAll(keepOriginals: true) { try FileManager.default.removeItem(at: $0) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.path))
        XCTAssertEqual(try left(base), ["Claude-AI/Gotovi videi/Drugi-v1.mp4", "Claude-AI/Rilsovi/.obrisani-rilsovi.json", "Claude-AI/Rilsovi/Drugi/auto-rils/rils.json", "rils-disk"])
    }

    func testDeleteAllCanLeaveWhatTheUserPutIn() throws {
        let files = [("auto-rils/rils.json", "{}"), ("kadrovi/more.mp4", "1"), ("glas/g.wav", "1"), ("ugovor.docx", "1"), ("auto-rils/R-v1.fcproj", project("kadrovi/more.mp4")), ("auto-rils/moj.mp4", "1")]
        let f = try reelFolder(files), s = try ReelStorage.measure(f)
        XCTAssertEqual(s.originals.sorted(), ["glas/g.wav", "kadrovi/more.mp4", "ugovor.docx"])
        let before = try left(f)
        XCTAssertThrowsError(try s.deleteAll(keepOriginals: true) { _ in throw RilsError("nema") })
        XCTAssertEqual(try left(f), before)
        try s.deleteAll(keepOriginals: true) { try FileManager.default.removeItem(at: $0) }
        XCTAssertEqual(try left(f), ["glas/g.wav", "kadrovi/more.mp4", "ugovor.docx"])
        XCTAssertFalse(ReelStorage.isReel(f))
        let g = try reelFolder(files)
        try ReelStorage.measure(g).deleteAll(keepOriginals: false) { try FileManager.default.removeItem(at: $0) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: g.path))
    }
}
