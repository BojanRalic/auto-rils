import Foundation
import CoreGraphics
import CoreText
import AVFoundation

/// Remembers which footage the last reels used.
public enum History {
    struct Entry: Codable { var folder: String; var date: Date; var files: Set<String> }
    static var url: URL { AppFolders.support.appendingPathComponent("istorija.json") }
    static func load() -> [Entry] { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? [] }
    /// Footage from the five latest reels, without the reel in this folder.
    public static func recent(besides folder: URL) -> [String: String] {
        var out: [String: String] = [:]
        for e in load().filter({ $0.folder != folder.path }).sorted(by: { $0.date > $1.date }).prefix(5).reversed() {
            for f in e.files { out[f] = URL(fileURLWithPath: e.folder).lastPathComponent }
        }
        return out
    }
    static func record(_ folder: URL, _ assets: [MediaAsset]) {
        var all = load().filter { $0.folder != folder.path }
        all.append(Entry(folder: folder.path, date: .now, files: Set(assets.map(\.fingerprint))))
        try? JSONEncoder().encode(Array(all.sorted { $0.date > $1.date }.prefix(60))).write(to: url, options: .atomic)
    }
}

/// A first draft for the post, made only from the reel's own words.
public enum PostText {
    /// Kept apart: "more" is an empty word in English and the sea in Serbian.
    static func stop(_ language: String) -> Set<String> { language == "en" ? english : serbian }
    static let serbian = Set("""
    ali ako bez bila bile bili bilo bio biti ceo cela da dana danas dakle do dok dobar dobro ga gde i ih ili ima imam imamo iz iako ja jedan jedna jedno jer jos je kada kad kako kao koja koje koji kod koliko ko kroz li malo mene meni mi mnogo moj moja moje moze mozete mogu moram mora na nam nama nas neki neko nego nema nesto ni nije nisu njih njega o od ona one oni ono ovaj ova ove ovo ovde onda pa po posle pre preko prvo sa sada samo se sebe si smo ste su sve svi svima sto ta tako taj te ti to toga tu u uvek uz vam vama vas vec veoma vi za zato znaci zbog
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    static let english = Set("""
    about after again all also always and any are because been before being but can could did does dont down each even every everyone first follow for from get going good had has have hello her here him his how into its just know last like little look make many more most much never not now off one only other our out over really said second see she should simple small some something still such than that the their them then there these they thing things this three those through time today too two under until very want was way were what when where which while who why will with without would you your
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    public static func draft(words: [String], settings s: ReelSettings, files: [String]) -> String {
        var sentences: [[String]] = [], cur: [String] = []
        // Long spoken sentences are cut at a comma, a post needs short ones.
        for w in words { cur.append(w); let c = w.last ?? " "; if ".!?…".contains(c) || (c == "," && cur.count >= 9) { sentences.append(cur); cur = [] } }
        if !cur.isEmpty { sentences.append(cur) }
        let stop = stop(s.language)
        var count: [String: Int] = [:]
        for w in words { let k = Keywords.key(w); if k.count >= 4, !stop.contains(k) { count[k, default: 0] += 1 } }
        func weight(_ t: [String]) -> Double { Double(t.map { count[Keywords.key($0)] ?? 0 }.reduce(0, +)) / Double(t.count + 4) }
        func clean(_ x: [String]) -> String { let t = x.joined(separator: " "); return t.hasSuffix(",") ? String(t.dropLast()) + "." : t }
        sentences = sentences.map { [clean($0)].flatMap { $0.split(separator: " ").map(String.init) } }
        let title = [s.headline, s.coverText].first { !$0.isEmpty }
        let hook = title ?? sentences.first(where: { $0.count > 3 })?.joined(separator: " ") ?? ""
        let body = sentences.enumerated().filter { $0.element.joined(separator: " ") != hook && $0.element.count > 3 }
            .sorted { weight($0.element) > weight($1.element) }.prefix(2).sorted { $0.offset < $1.offset }.map { $0.element.joined(separator: " ") }
        // File names carry nouns, so they come first; Serbian verb endings make poor hashtags.
        var tags: [String] = []
        for f in files { for t in Keywords.tokens(f) where t.count >= 3 && !tags.contains(t) && !stop.contains(t) { tags.append(t) } }
        tags = Array(tags.prefix(4))
        for k in count.sorted(by: { ($0.value, $0.key.count, $1.key) > ($1.value, $1.key.count, $0.key) }).map(\.key)
            where !tags.contains(where: { Keywords.matches($0, k) }) && !(s.language == "sr" && (k.hasPrefix("naj") || ["mo", "te", "ti", "zi"].contains(String(k.suffix(2))))) { tags.append(k) }
        return [hook, body.joined(separator: " "), s.endText, tags.prefix(6).map { "#" + $0 }.joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// Cover pictures: a clean frame of the reel with an optional title.
enum Cover {
    static func draw(_ frame: CGImage, text: String, settings s: ReelSettings, to url: URL) throws {
        let W = 1080, H = 1920
        guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw RilsError("Naslovna slika nije napravljena.") }
        c.interpolationQuality = .high
        c.draw(frame, in: CGRect(x: 0, y: 0, width: W, height: H))
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty {
            let m = TextMeter(font: s.font, style: s.fontStyle), (lines, size) = wrap(t, m)
            let lh = m.lineHeight(size) * 0.98
            // Profile grids show the middle 3:4 of a cover, so the title sits low in the middle.
            var y = Double(H) - 1360 + Double(lines.count - 1) * lh / 2
            for l in lines {
                let w = m.width(l, size: size)
                for (stroke, color) in [(true, "#000000"), (false, s.textHex)] {
                    var a: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): m.ct(size), .init(kCTForegroundColorAttributeName as String): hex(color)]
                    if stroke { a[.init(kCTStrokeWidthAttributeName as String)] = 16.0; a[.init(kCTStrokeColorAttributeName as String)] = hex(color) }
                    c.setLineJoin(.round); c.textPosition = CGPoint(x: (Double(W) - w) / 2, y: y)
                    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: l, attributes: a)), c)
                }
                y -= lh
            }
            c.setFillColor(hex(s.accentHex))
            c.addPath(CGPath(roundedRect: CGRect(x: W / 2 - 60, y: Int(y + lh) - 70, width: 120, height: 12), cornerWidth: 6, cornerHeight: 6, transform: nil)); c.fillPath()
        }
        guard let img = c.makeImage(), ImageAnalysis.writeJPEG(img, to: url) else { throw RilsError("Naslovna slika nije sačuvana.") }
    }
    static func wrap(_ t: String, _ m: TextMeter) -> ([String], Double) {
        let w = t.split(whereSeparator: \.isWhitespace).map(String.init)
        /// Breaks into `n` lines whose longest line is as short as possible.
        func even(_ from: Int, _ n: Int, _ size: Double) -> ([String], Double) {
            if n == 1 { let l = w[from...].joined(separator: " "); return ([l], m.width(l, size: size)) }
            return (from + 1...w.count - n + 1).map { i -> ([String], Double) in
                let l = w[from..<i].joined(separator: " "), rest = even(i, n - 1, size)
                return ([l] + rest.0, max(m.width(l, size: size), rest.1))
            }.min { $0.1 < $1.1 }!
        }
        for size in stride(from: 128.0, through: 48, by: -4) {
            for n in 1...min(3, w.count) { let r = even(0, n, size); if r.1 <= 740 { return (r.0, size) } }
        }
        return ([t], 48)
    }
    static func hex(_ h: String) -> CGColor {
        let v = Int(h.dropFirst(), radix: 16) ?? 0xffffff
        return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

/// Small video for watching inside the app, plus an automatic check of the finished picture and sound.
public enum Preview {
    public static func render(_ project: URL) async throws -> URL {
        // In its own folder, so nobody posts the small preview by mistake.
        let dir = project.deletingLastPathComponent().appendingPathComponent("pregledi")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(project.deletingPathExtension().lastPathComponent + "-pregled.mp4")
        let p = Process()
        p.executableURL = try Tools.find("filmcraft-cli")
        p.arguments = ["--project", project.path, "export", out.path, "--format", "h264", "--scale", "0.4", "--allow-offline", "--settings", #"{"bitrateKbps":3000,"hardwareEncoding":"auto","gpuRendering":"auto"}"#]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
        await withTaskCancellationHandler { await Task.detached { p.waitUntilExit() }.value } onCancel: { p.terminate() }
        try Task.checkCancellation()
        guard p.terminationStatus == 0 else { throw RilsError("Brzi pregled nije napravljen. Projekat je ispravno sačuvan i može da se otvori u FilmCraft-u.") }
        return out
    }

    /// Returns plain sentences about anything that looks wrong; empty when all is well.
    public static func check(_ video: URL, expected seconds: Double, silent: Bool) throws -> [String] {
        var notes: [String] = []
        let a = AVURLAsset(url: video)
        guard let t = a.tracks(withMediaType: .video).first else { return ["Pregled nema sliku."] }
        let r = try AVAssetReader(asset: a)
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])
        o.alwaysCopiesSampleData = false; r.add(o); r.startReading()
        var black: Double?, frames = 0
        while let b = o.copyNextSampleBuffer() {
            guard let px = CMSampleBufferGetImageBuffer(b) else { continue }
            CVPixelBufferLockBaseAddress(px, .readOnly); defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
            let base = CVPixelBufferGetBaseAddressOfPlane(px, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(px, 0)
            var bright = 0
            for y in stride(from: 4, to: CVPixelBufferGetHeightOfPlane(px, 0), by: 12) { for x in stride(from: 4, to: CVPixelBufferGetWidthOfPlane(px, 0), by: 12) where base[y * row + x] > 20 { bright += 1 } }
            if bright == 0, black == nil { black = Double(frames) / Double(Zones.fps) }
            frames += 1
        }
        if let b = black { notes.append("Potpuno crna slika na \(ReelBuilder.clock(b)).") }
        if abs(Double(frames) / Double(Zones.fps) - seconds) > 0.2 { notes.append("Pregled traje drugačije od plana.") }
        if !silent {
            let l = AudioAnalysis.loudness(try AudioAnalysis.loadMono(video, rate: 16000), rate: 16000)
            if l < -28 { notes.append("Zvuk je vrlo tih.") }
        }
        return notes
    }
}
