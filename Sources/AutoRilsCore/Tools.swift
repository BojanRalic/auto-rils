import Foundation

public enum Tools {
    /// Bundled inside the app first, then the developer's own copies.
    public static func find(_ name: String) throws -> URL {
        let options = [Bundle.main.resourceURL?.appendingPathComponent("bin/\(name)"),
                       URL(fileURLWithPath: "vendor/\(name)"), // when run from the source folder
                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/\(name)")]
        for u in options.compactMap({ $0 }) where FileManager.default.isReadableFile(atPath: u.path) { return u }
        throw RilsError("Nedostaje pomoćni program \(name). Ponovo instaliraj Auto Rils.")
    }
}

extension Process {
    /// Runs the program to its end. `waitUntilExit` can miss the end of a program and then wait forever.
    func finish(reading out: Pipe? = nil) async throws -> Data {
        let ended = DispatchSemaphore(value: 0)
        terminationHandler = { _ in ended.signal() }
        try run()
        let d = await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                DispatchQueue.global(qos: .userInitiated).async {
                    let d = out?.fileHandleForReading.readDataToEndOfFile() ?? Data()
                    ended.wait()
                    c.resume(returning: d)
                }
            }
        } onCancel: { terminate() }
        try Task.checkCancellation()
        return d
    }
}

/// Speech recognition runs on this Mac. The app carries a small model for each language; the large one is an optional download.
public struct SpeechModel: Equatable {
    public let id: String, size: Int64
    let dtw: String // which whisper.cpp preset finds the word times
    var bundled = true

    public static let english = SpeechModel(id: "ggml-small.en-q5_1.bin", size: 190_098_681, dtw: "small.en")
    public static let serbian = SpeechModel(id: "ggml-small-sr-distill-v3-q5_1.bin", size: 190_085_504, dtw: "small")
    public static let large = SpeechModel(id: "ggml-large-v3-turbo-q5_0.bin", size: 574_041_195, dtw: "large.v3.turbo", bundled: false)
    static let source = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q5_0.bin")!

    public static let largeKey = "largeSpeechModel"
    /// Used once it is downloaded, until the user switches it off.
    static var useLarge: Bool { large.installed && UserDefaults.standard.object(forKey: largeKey) as? Bool ?? true }
    static func pick(_ language: String, large useLarge: Bool = useLarge) -> SpeechModel { useLarge ? large : language == "en" ? english : serbian }

    var url: URL {
        guard bundled else { return AppFolders.support.appendingPathComponent("models/\(id)") }
        let inside = Bundle.main.resourceURL?.appendingPathComponent("models/\(id)")
        if let inside, FileManager.default.fileExists(atPath: inside.path) { return inside }
        return URL(fileURLWithPath: "vendor/models/\(id)") // when run from the source folder
    }
    public var installed: Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) == size }
    public static func deleteLarge() throws { try FileManager.default.removeItem(at: large.url) }
    /// Goes on where a broken connection, or quitting the app, stopped the last attempt.
    public static func downloadLarge(progress: @escaping (Double) -> Void) async throws {
        try await Download.fetch(source, to: large.url, size: large.size, sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", progress: progress)
    }
}

public enum Transcriber {
    static func run(_ tool: String, _ args: [String]) async throws -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = try Tools.find(tool); p.arguments = args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        let d = try await p.finish(reading: out)
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }

    /// Joins what the voice detector found into parts that are recognised one by one. Several sentences with pauses
    /// between them in one go made the Serbian model skip whole sentences, and silence made it invent words.
    static func parts(_ speech: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for s in speech {
            if let l = out.last {
                let gap = s.lowerBound - l.upperBound, short = min(s.upperBound - s.lowerBound, l.upperBound - l.lowerBound) < 1.5
                if gap < (short ? 2 : 0.8), s.upperBound - l.lowerBound <= 28 { out[out.count - 1] = l.lowerBound...s.upperBound; continue }
            }
            out.append(s)
        }
        return out
    }
    /// A little air around each part, never reaching into its neighbour.
    static func air(_ parts: [ClosedRange<Double>], duration: Double) -> [ClosedRange<Double>] {
        parts.enumerated().map { i, p in
            let before = i > 0 ? (p.lowerBound - parts[i - 1].upperBound) / 2 : p.lowerBound
            let after = i + 1 < parts.count ? (parts[i + 1].lowerBound - p.upperBound) / 2 : max(0, duration - p.upperBound)
            return p.lowerBound - min(0.25, before)...p.upperBound + min(0.25, after)
        }
    }
    /// Stretches of voice, at least 0.4 s long, that no word covers.
    static func holes(_ words: [Word], in part: ClosedRange<Double>, voice: [ClosedRange<Double>], quiet: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var free = voice.filter { $0.overlaps(part) }.map { $0.clamped(to: part) }
        // A word takes at most about 0.08 s for each letter; a number is spoken much longer than it is written.
        let covered = words.map { w in w.start - 0.1...w.start + 0.25 + 0.08 * Double(w.text.reduce(0) { $0 + ($1.isNumber ? 6 : 1) }) }
        for c in covered + quiet {
            free = free.flatMap { f -> [ClosedRange<Double>] in
                guard f.overlaps(c) else { return [f] }
                return (f.lowerBound < c.lowerBound ? [f.lowerBound...c.lowerBound] : []) + (f.upperBound > c.upperBound ? [c.upperBound...f.upperBound] : [])
            }
        }
        var out: [ClosedRange<Double>] = [], sound = 0.0
        func close() { if let l = out.last, sound < 0.4 || l.upperBound - l.lowerBound < 0.4 { out.removeLast() } }
        for f in free {
            if let l = out.last, f.lowerBound - l.upperBound < 1, !words.contains(where: { $0.start > l.upperBound && $0.start < f.lowerBound }) {
                out[out.count - 1] = l.lowerBound...f.upperBound; sound += f.upperBound - f.lowerBound
            } else { close(); out.append(f); sound = f.upperBound - f.lowerBound }
        }
        close()
        return out
    }
    /// Cuts a part at the pauses around the voice that was left without words. The words of one attempt may stand on the
    /// sound of the other, so it also looks back by the length of the hole. Without a pause it cuts at the quietest moment.
    static func split(_ part: ClosedRange<Double>, at holes: [ClosedRange<Double>], quiet: [ClosedRange<Double>], level: (Double) -> Double) -> [ClosedRange<Double>] {
        var cuts: [ClosedRange<Double>] = []
        let pauses = quiet.filter { $0.upperBound - $0.lowerBound >= 0.2 && $0.lowerBound > part.lowerBound + 0.3 && $0.upperBound < part.upperBound - 0.3 }
        for h in holes {
            let near = pauses.filter { $0.upperBound > 2 * h.lowerBound - h.upperBound - 1 && $0.lowerBound < h.upperBound + 0.5 }
            if near.isEmpty, let q = stride(from: h.lowerBound - 0.3, to: h.lowerBound + 0.3, by: 0.02).filter({ $0 > part.lowerBound + 0.3 && $0 < part.upperBound - 0.3 }).min(by: { level($0) < level($1) }) { cuts.append(q...q) }
            cuts += near + [pauses.last { $0.upperBound <= h.lowerBound }, pauses.first { $0.lowerBound >= h.upperBound }].compactMap { $0 }
        }
        var out = [part]
        for c in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let l = out[out.count - 1]
            if c.lowerBound - l.lowerBound > 0.3, l.upperBound - c.upperBound > 0.3 { out[out.count - 1] = l.lowerBound...c.lowerBound; out.append(c.upperBound...l.upperBound) }
        }
        return out
    }
    /// Loudness in the 40 ms around a moment.
    static func level(_ pcm: [Float], _ rate: Double, _ t: Double) -> Double {
        pcm[max(0, min(pcm.count, Int((t - 0.02) * rate)))..<max(0, min(pcm.count, Int((t + 0.02) * rate)))].reduce(0) { $0 + Double($1 * $1) }
    }
    /// Reads lines such as "Speech segment 0: start = 285.00, end = 1433.00", in hundredths of a second.
    static func spoken(_ text: String) -> [ClosedRange<Double>] {
        text.split(separator: "\n").compactMap { l in
            let n = l.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
            return l.hasPrefix("Speech segment") && n.count == 3 && n[1] < n[2] ? n[1] / 100...n[2] / 100 : nil
        }
    }

    public static func transcribe(_ files: [(name: String, load: () throws -> [Float])], settings: ReelSettings, progress: @escaping (String) -> Void) async throws -> [Word] {
        let model = SpeechModel.pick(settings.language), rate = 16000.0
        guard model.installed else { throw RilsError("Nedostaje model za govor. Ponovo instaliraj Auto Rils.") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("auto-rils-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var hint = settings.language == "sr" ? "Dobar dan, ovo je srpski tekst, latinicom. Gde je lepo vreme? Čaj, šuma, đak, ćuprija, život."
                                             : "Hello. This is a clear English text. It has short sentences. Each one ends with a full stop."
        if !settings.glossary.isEmpty { hint += " " + settings.glossary.joined(separator: ", ") + "." }
        var all: [Word] = [], unwritten: [Word] = []
        for (i, f) in files.enumerated() {
            try Task.checkCancellation()
            progress("Slušam \(f.name)")
            let pcm = try f.load(), wav = tmp.appendingPathComponent("\(i).wav"), failed = RilsError("Prepoznavanje govora nije uspelo za \(f.name).")
            try AudioAnalysis.writeWav16k(pcm, to: wav)
            guard let found = try await run("whisper-vad-speech-segments", ["-vm", Tools.find("ggml-silero-v6.2.0.bin").path, "-vmsd", "28", "-np", "-f", wav.path]) else { throw failed }
            let voice = spoken(found), speech = parts(voice), duration = Double(pcm.count) / rate, quiet = AudioAnalysis.silences(pcm, rate: rate)
            guard !speech.isEmpty else { continue }
            func recognise(_ parts: [ClosedRange<Double>], _ name: String) async throws -> [[Word]] {
                var args = ["-m", model.url.path, "-l", settings.language, "-ojf", "-ml", "1", "-sow", "-dtw", model.dtw, "-nfa", "-np", "--prompt", hint]
                for (k, p) in parts.enumerated() {
                    let u = tmp.appendingPathComponent("\(i)-\(name)\(k)")
                    try AudioAnalysis.writeWav16k(Array(pcm[min(pcm.count, Int(p.lowerBound * rate))..<min(pcm.count, Int(p.upperBound * rate))]), to: u.appendingPathExtension("wav"))
                    args += ["-f", u.appendingPathExtension("wav").path, "-of", u.path]
                }
                guard try await run("whisper-cli", args) != nil else { throw failed }
                return try parts.enumerated().map { k, p in
                    guard let d = try? Data(contentsOf: tmp.appendingPathComponent("\(i)-\(name)\(k).json")) else { throw failed }
                    let from = p.lowerBound, inside = quiet.filter { $0.overlaps(p) }.map { $0.clamped(to: p) }
                    return try parse(d, file: i, silences: inside.map { $0.lowerBound - from...$0.upperBound - from }, duration: p.upperBound - from, glossary: settings.glossary)
                        .map { var w = $0; w.start += from; w.end += from; return w }
                }
            }
            typealias Heard = (piece: ClosedRange<Double>, words: [Word])
            func missed(_ h: Heard) -> [ClosedRange<Double>] { holes(h.words, in: h.piece, voice: voice, quiet: quiet) }
            func seconds(_ h: [Heard]) -> Double { h.flatMap(missed).reduce(0) { $0 + $1.upperBound - $1.lowerBound } }
            let first = zip(speech, try await recognise(air(speech, duration: duration), "")).map { [Heard($0, $1)] }
            // When a sentence is said twice, the model likes to write it down once. Where it left voice without words,
            // listen again, this time to each side of the pause on its own.
            var heard = first
            for round in 1...3 {
                let new = heard.map { $0.flatMap { h in split(h.piece, at: missed(h), quiet: quiet) { level(pcm, rate, $0) } } }
                let old = Dictionary(heard.joined().map { ($0.piece, $0.words) }) { a, _ in a }
                let open = new.joined().filter { old[$0] == nil }
                if open.isEmpty { break }
                let fresh = Dictionary(zip(open, try await recognise(air(open, duration: duration), "\(round)-"))) { a, _ in a }
                heard = new.map { $0.map { ($0, fresh[$0] ?? old[$0] ?? []) } }
            }
            for k in heard.indices where seconds(heard[k]) >= seconds(first[k]) { heard[k] = first[k] }
            for h in heard.joined() {
                let left = missed(h).filter { $0.upperBound - $0.lowerBound >= 0.6 }
                unwritten += left.map { Word(text: "", start: $0.lowerBound, end: $0.upperBound, file: i) }
                var own = h.words
                // whisper places the first word up to 0.4 s late, which would clip the start of the voice
                if let w = own.first, !left.contains(where: { $0.lowerBound < w.start }) { own[0].start = min(w.start, h.piece.lowerBound) }
                all += own
            }
        }
        guard !all.isEmpty else { throw RilsError("Ne čujem govor. Ako u snimku niko ne priča, prebaci ga u folder kadrovi.") }
        SpeechEditor.suggest(&all, language: settings.language)
        return SpeechEditor.mark(unwritten, in: all)
    }

    static func parse(_ data: Data, file: Int, silences: [ClosedRange<Double>], duration: Double, glossary: [String]) throws -> [Word] {
        // Tokens may split a letter in two bytes, so decode leniently and use only the whole-word text.
        let text = String(decoding: data, as: UTF8.self)
        guard let j = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let segs = j["transcription"] as? [[String: Any]] else { throw RilsError("Nečitljiv odgovor modela za govor.") }
        var words: [Word] = []
        for s in segs {
            let raw = Latin.fromCyrillic((s["text"] as? String ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
            guard raw.contains(where: { $0.isLetter || $0.isNumber }), !raw.hasPrefix("["), !raw.hasPrefix("(") else {
                if let l = words.indices.last, raw.count == 1, ".,!?".contains(raw) { words[l].text += raw }
                continue
            }
            let off = (s["offsets"] as? [String: Any])?["from"] as? Double ?? 0
            let dtw = (s["tokens"] as? [[String: Any]])?.compactMap { $0["t_dtw"] as? Double }.first { $0 >= 0 }
            words.append(Word(text: raw, start: dtw.map { $0 / 100 } ?? off / 1000, end: 0, file: file))
        }
        for i in words.indices { // a pause that ends near a word tells exactly where the word begins
            if let s = silences.min(by: { abs($0.upperBound - words[i].start) < abs($1.upperBound - words[i].start) }),
               abs(s.upperBound - words[i].start) < 0.3, i == 0 || words[i - 1].start < s.lowerBound { words[i].start = s.upperBound }
            if i > 0 { words[i].start = max(words[i].start, words[i - 1].start + 0.04) }
        }
        for i in words.indices {
            let next = i + 1 < words.count ? words[i + 1].start : duration
            let quiet = silences.first { $0.lowerBound > words[i].start + 0.04 && $0.lowerBound < next }
            words[i].end = min(next, quiet?.lowerBound ?? next, words[i].start + 2.5)
        }
        for g in glossary { apply(g, to: &words) }
        return words
    }

    /// Restores the exact spelling of a known name when the model wrote it with other capitals or marks.
    static func apply(_ name: String, to words: inout [Word]) {
        let parts = name.split(separator: " ").map(String.init)
        guard !parts.isEmpty, words.count >= parts.count else { return }
        for i in 0...(words.count - parts.count) where (0..<parts.count).allSatisfy({ Keywords.key(words[i + $0].text) == Keywords.key(parts[$0]) }) {
            for k in parts.indices { words[i + k].text = parts[k] + words[i + k].text.trailing(".,!?;:…") }
        }
    }
}

private extension String {
    func trailing(_ set: String) -> String { String(reversed().prefix { set.contains($0) }.reversed()) }
}

public enum Latin {
    static let map: [Character: String] = ["а":"a","б":"b","в":"v","г":"g","д":"d","ђ":"đ","е":"e","ж":"ž","з":"z","и":"i","ј":"j","к":"k","л":"l","љ":"lj","м":"m","н":"n","њ":"nj","о":"o","п":"p","р":"r","с":"s","т":"t","ћ":"ć","у":"u","ф":"f","х":"h","ц":"c","ч":"č","џ":"dž","ш":"š"]
    public static func fromCyrillic(_ s: String) -> String {
        var out = ""
        for c in s {
            if let l = map[c] { out += l }
            else if let low = c.lowercased().first, let l = map[low] { out += l.prefix(1).uppercased() + l.dropFirst() }
            else { out.append(c) }
        }
        return out
    }
}

public enum Keywords {
    static func key(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "đ", with: "dj").folding(options: .diacriticInsensitive, locale: nil).filter { $0.isLetter || $0.isNumber }
    }
    /// Words that look like a noun with the same root ("mora" is "must" far more often than "seas").
    static let ignore: Set<String> = ["mora", "moram", "moras", "moramo", "morate", "moraju", "mogu", "img", "dji", "vid", "video", "slika", "photo", "image", "kadar", "clip", "snimak", "final", "copy", "whatsapp", "screenshot", "pexels", "pixabay", "unsplash"]
    static let beforeNoun: Set<String> = ["pored", "kod", "do", "iz", "od", "preko", "blizu", "duz", "iznad", "ispod", "oko", "nasred", "kraj", "sred"]
    static func tokens(_ fileName: String) -> [String] {
        fileName.split { !$0.isLetter }.map { key(String($0)) }.filter { $0.count >= 3 && !ignore.contains($0) }
    }
    /// Serbian endings change ("more", "moru", "morem"), so words match on their common root.
    static func matches(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if ignore.contains(b) { return false }
        let n = min(a.count, b.count)
        guard n >= 3, abs(a.count - b.count) <= 3 else { return false }
        let root = n <= 4 ? 3 : max(4, Int((Double(n) * 0.75).rounded()))
        guard n > root || (n == 3 && abs(a.count - b.count) <= 1) else { return a.hasPrefix(b) || b.hasPrefix(a) }
        return a.prefix(root) == b.prefix(root)
    }
}
