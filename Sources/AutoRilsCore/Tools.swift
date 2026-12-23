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
        try p.run()
        let d = await withTaskCancellationHandler {
            await Task.detached { let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return d }.value
        } onCancel: { p.terminate() }
        try Task.checkCancellation()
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
        var all: [Word] = []
        for (i, f) in files.enumerated() {
            try Task.checkCancellation()
            progress("Slušam \(f.name)")
            let pcm = try f.load(), wav = tmp.appendingPathComponent("\(i).wav"), failed = RilsError("Prepoznavanje govora nije uspelo za \(f.name).")
            try AudioAnalysis.writeWav16k(pcm, to: wav)
            guard let found = try await run("whisper-vad-speech-segments", ["-vm", Tools.find("ggml-silero-v6.2.0.bin").path, "-vmsd", "28", "-np", "-f", wav.path]) else { throw failed }
            let speech = parts(spoken(found)), parts = air(speech, duration: Double(pcm.count) / rate), quiet = AudioAnalysis.silences(pcm, rate: rate)
            guard !parts.isEmpty else { continue }
            var args = ["-m", model.url.path, "-l", settings.language, "-ojf", "-ml", "1", "-sow", "-dtw", model.dtw, "-nfa", "-np", "--prompt", hint]
            for (k, p) in parts.enumerated() {
                let u = tmp.appendingPathComponent("\(i)-\(k)")
                try AudioAnalysis.writeWav16k(Array(pcm[min(pcm.count, Int(p.lowerBound * rate))..<min(pcm.count, Int(p.upperBound * rate))]), to: u.appendingPathExtension("wav"))
                args += ["-f", u.appendingPathExtension("wav").path, "-of", u.path]
            }
            guard try await run("whisper-cli", args) != nil else { throw failed }
            for (k, p) in parts.enumerated() {
                guard let d = try? Data(contentsOf: tmp.appendingPathComponent("\(i)-\(k).json")) else { throw failed }
                let from = p.lowerBound, inside = quiet.filter { $0.overlaps(p) }.map { $0.clamped(to: p) }
                var words = try parse(d, file: i, silences: inside.map { $0.lowerBound - from...$0.upperBound - from }, duration: p.upperBound - from, glossary: settings.glossary)
                    .map { var w = $0; w.start += from; w.end += from; return w }
                // whisper places the first word up to 0.4 s late, which would clip the start of the voice
                if let w = words.first, w.start > speech[k].lowerBound { words[0].start = speech[k].lowerBound }
                all += words
            }
        }
        guard !all.isEmpty else { throw RilsError("Ne čujem govor. Ako u snimku niko ne priča, prebaci ga u folder kadrovi.") }
        SpeechEditor.suggest(&all, language: settings.language)
        return all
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
