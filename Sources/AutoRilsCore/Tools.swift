import Foundation

public enum Tools {
    /// Bundled inside the app first, then the developer's own copies.
    public static func find(_ name: String) throws -> URL {
        let options = [Bundle.main.resourceURL?.appendingPathComponent("bin/\(name)"),
                       URL(fileURLWithPath: "vendor/\(name)"), // when run from the source folder
                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/\(name)")]
        for u in options.compactMap({ $0 }) where FileManager.default.isExecutableFile(atPath: u.path) { return u }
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
    public static func downloadLarge(progress: @escaping (Double) -> Void) async throws {
        final class Watch: NSObject, URLSessionDownloadDelegate {
            let report: (Double) -> Void
            init(_ r: @escaping (Double) -> Void) { report = r }
            func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo l: URL) {}
            func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten t: Int64, totalBytesExpectedToWrite e: Int64) {
                report(Double(t) / Double(max(e, 1)))
            }
        }
        let (tmp, resp) = try await URLSession.shared.download(from: source, delegate: Watch(progress))
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              (try? FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? Int64) == large.size else {
            throw RilsError("Model za govor nije preuzet do kraja. Proveri internet i pokušaj ponovo.")
        }
        let url = large.url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmp, to: url)
    }
}

public enum Transcriber {
    public static func transcribe(_ files: [(name: String, load: () throws -> [Float])], settings: ReelSettings, progress: @escaping (String) -> Void) async throws -> [Word] {
        let model = SpeechModel.pick(settings.language)
        guard model.installed else { throw RilsError("Nedostaje model za govor. Ponovo instaliraj Auto Rils.") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("auto-rils-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var all: [Word] = []
        for (i, f) in files.enumerated() {
            try Task.checkCancellation()
            progress("Slušam \(f.name)")
            let pcm = try f.load()
            let wav = tmp.appendingPathComponent("\(i).wav"), out = tmp.appendingPathComponent("\(i)")
            try AudioAnalysis.writeWav16k(pcm, to: wav)
            var hint = settings.language == "sr" ? "Dobar dan, ovo je srpski tekst, latinicom. Gde je lepo vreme? Čaj, šuma, đak, ćuprija, život."
                                                 : "Hello. This is a clear English text. It has short sentences. Each one ends with a full stop."
            if !settings.glossary.isEmpty { hint += " " + settings.glossary.joined(separator: ", ") + "." }
            let p = Process()
            p.executableURL = try Tools.find("whisper-cli")
            p.arguments = ["-m", model.url.path, "-f", wav.path, "-l", settings.language, "-ojf", "-of", out.path,
                           "-ml", "1", "-sow", "-dtw", model.dtw, "-nfa", "-np", "--prompt", hint]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run()
            await withTaskCancellationHandler { await Task.detached { p.waitUntilExit() }.value } onCancel: { p.terminate() }
            try Task.checkCancellation()
            guard p.terminationStatus == 0, let d = try? Data(contentsOf: out.appendingPathExtension("json")) else {
                throw RilsError("Prepoznavanje govora nije uspelo za \(f.name).")
            }
            all += try parse(d, file: i, silences: AudioAnalysis.silences(pcm, rate: 16000), duration: Double(pcm.count) / 16000,
                             glossary: settings.glossary)
        }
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
