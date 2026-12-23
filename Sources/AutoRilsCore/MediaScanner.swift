import Foundation
import AVFoundation
import CoreGraphics

public enum MediaScanner {
    static let video: Set<String> = ["mp4", "mov", "m4v"]
    static let photo: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff"]
    static let audio: Set<String> = ["wav", "mp3", "m4a", "aac", "aif", "aiff", "flac"]

    /// Creates glas, muzika, kamera, kadrovi and logo inside the folder. Existing folders are left alone.
    public static func createSubfolders(in folder: URL) throws {
        for r in MediaRole.allCases {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(r.rawValue), withIntermediateDirectories: true)
        }
    }

    /// A name that is safe as a folder name on any disk.
    public static func folderName(_ typed: String) -> String {
        let t = typed.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return String(t.drop { $0 == "." }.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    /// Makes <place>/<name> with all subfolders inside. Never touches a folder that already exists.
    public static func createReel(named typed: String, in place: URL) throws -> URL {
        let name = folderName(typed), url = place.appendingPathComponent(name)
        guard !name.isEmpty else { throw RilsError("Upiši ime rilsa.") }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw RilsError("Folder „\(name)“ već postoji na tom mestu. Upiši drugo ime.") }
        do { try createSubfolders(in: url) } catch { throw RilsError("Ne mogu da napravim folder na tom mestu. Izaberi drugo mesto.") }
        return url
    }

    /// A folder of reel folders is added as several reels.
    public static func reels(in folder: URL) -> [URL] {
        func dirs(_ u: URL) -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []).filter(\.hasDirectoryPath) }
        func isReel(_ u: URL) -> Bool { dirs(u).contains { MediaRole(rawValue: $0.lastPathComponent.lowercased()) != nil } }
        let inside = dirs(folder).filter(isReel).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        // One reel may keep role folders inside a role folder, so a single match does not make this a collection.
        return inside.isEmpty || (inside.count == 1 && isReel(folder)) ? [folder] : inside
    }

    /// Every file the scan would look at, with the role its folder gives it.
    static func files(in folder: URL) -> [(URL, MediaRole)] {
        let fm = FileManager.default
        var found: [(URL, MediaRole)] = []
        func list(_ u: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        let top = list(folder)
        for r in MediaRole.allCases {
            for d in top where d.lastPathComponent.lowercased() == r.rawValue { found += list(d).map { ($0, r) } }
        }
        // Subfolders "pre" and "posle" work next to "kadrovi" and inside it.
        let deeper = top.filter { $0.lastPathComponent.lowercased() == "kadrovi" }.flatMap(list) + top
        for d in deeper where ["pre", "posle"].contains(d.lastPathComponent.lowercased()) { found += list(d).map { ($0, .kadrovi) } }
        // Pictures and clips dropped straight into the folder count as footage.
        found += top.filter { video.contains($0.pathExtension.lowercased()) || photo.contains($0.pathExtension.lowercased()) }.map { ($0, .kadrovi) }
        return found
    }

    /// Changes as soon as a file is added, removed, replaced or still being copied.
    public static func signature(of folder: URL) -> String { files(in: folder).map { cacheKey($0.0, $0.1) }.sorted().joined(separator: "\n") }

    public static func scan(folder: URL, progress: @escaping (String, Double) -> Void) async throws -> [MediaAsset] {
        let found = files(in: folder)

        // Three files at a time keeps an 8 GB Mac responsive. Unchanged files come from the cache.
        var known = loadCache(folder), done = 0
        var results = [MediaAsset?](repeating: nil, count: found.count)
        let work = found
        func finish(_ i: Int, _ a: MediaAsset?) { results[i] = a; done += 1; progress(work[i].0.lastPathComponent, Double(done) / Double(max(1, work.count))) }
        try await withThrowingTaskGroup(of: (Int, MediaAsset?).self) { group in
            var running = 0
            for (i, (url, role)) in work.enumerated() {
                if var hit = known[cacheKey(url, role)] { hit.url = url; hit.problem = nil; finish(i, hit); continue }
                if running >= 3, let (j, a) = try await group.next() { finish(j, a); running -= 1 }
                try Task.checkCancellation()
                group.addTask { (i, await analyze(url, role: role)) }
                running += 1
            }
            while let (j, a) = try await group.next() { finish(j, a) }
        }
        known = [:]
        for (i, a) in results.enumerated() { if let a { known[cacheKey(work[i].0, work[i].1)] = a } }
        saveCache(known, folder)
        var out = results.compactMap { $0 }
        flagProblems(&out)
        return out
    }

    /// Name, size and date tell whether a file changed; the path may differ on another Mac.
    static func cacheKey(_ u: URL, _ r: MediaRole) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: u.path)
        return "1|\(r.rawValue)|\(u.lastPathComponent)|\(a?[.size] ?? 0)|\(Int((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0))"
    }
    static func cacheURL(_ f: URL) -> URL { f.appendingPathComponent("auto-rils/analiza.json") }
    static func loadCache(_ f: URL) -> [String: MediaAsset] {
        (try? Data(contentsOf: cacheURL(f))).flatMap { try? JSONDecoder().decode([String: MediaAsset].self, from: $0) } ?? [:]
    }
    static func saveCache(_ c: [String: MediaAsset], _ f: URL) {
        try? FileManager.default.createDirectory(at: cacheURL(f).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(c).write(to: cacheURL(f), options: .atomic)
    }

    static func analyze(_ url: URL, role: MediaRole) async -> MediaAsset? {
        let ext = url.pathExtension.lowercased()
        let created = (try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date) ?? .distantPast
        let pictureRole = role == .kadrovi || role == .kamera || role == .logo
        if photo.contains(ext), pictureRole {
            return autoreleasepool {
                guard let img = ImageAnalysis.loadUpright(url, maxSide: 1280),
                      let size = uprightSize(url) else { return nil }
                var a = MediaAsset(url: url, kind: .photo, role: role, duration: 0, width: size.width, height: size.height, hasAudio: false, created: created)
                a.hash = ImageAnalysis.hash(img)
                if role != .logo, let (s, _) = ImageAnalysis.stat(img, time: 0, previous: nil, wantEyes: true) { a.stats = [s] }
                return a
            }
        }
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration).seconds, dur.isFinite, dur > 0 else { return nil }
        let hasAudio = ((try? await asset.loadTracks(withMediaType: .audio)) ?? []).isEmpty == false
        if video.contains(ext), pictureRole, let t = try? await asset.loadTracks(withMediaType: .video).first,
           let (size, tf) = try? await t.load(.naturalSize, .preferredTransform) {
            let r = CGRect(origin: .zero, size: size).applying(tf)
            var a = MediaAsset(url: url, kind: .video, role: role, duration: dur, width: abs(r.width), height: abs(r.height), hasAudio: hasAudio, created: created)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 640, height: 640)
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)
            let count = max(3, min(24, Int(dur / 0.75)))
            var prev: [Double]?
            for i in 0..<count {
                let time = dur * (Double(i) + 0.5) / Double(count)
                guard let img = try? await gen.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { continue }
                autoreleasepool {
                    if i == 0 { a.hash = ImageAnalysis.hash(img) }
                    if let (s, l) = ImageAnalysis.stat(img, time: time, previous: prev, wantEyes: role == .kamera || i % 4 == 0) {
                        a.stats.append(s); prev = l
                    }
                }
            }
            return a.stats.isEmpty ? nil : a
        }
        if hasAudio, role == .glas || role == .muzika {
            return MediaAsset(url: url, kind: .audio, role: role, duration: dur, width: 0, height: 0, hasAudio: true, created: created)
        }
        return nil
    }

    static func uprightSize(_ url: URL) -> CGSize? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double else { return nil }
        let o = p[kCGImagePropertyOrientation] as? Int ?? 1
        return o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    static func flagProblems(_ all: inout [MediaAsset]) {
        for i in all.indices where all[i].role == .kadrovi && !all[i].stats.isEmpty {
            let s = all[i].stats, m = ColorPlanner.median
            if m(s.map(\.luma)) < 18 { all[i].problem = "Pretamno" }
            else if m(s.map(\.clipped)) > 0.45 { all[i].problem = "Presvetlo" }
            else if m(s.map(\.sharpness)) < 3 { all[i].problem = "Mutno" }
            else if m(s.map(\.neutralShare)) > 0.2, m(s.map(\.logG)) < -0.16 { all[i].problem = "Roze boja" }
            else if let j = all[..<i].firstIndex(where: { $0.role == .kadrovi && $0.problem == nil && $0.kind == all[i].kind
                && ($0.hash ^ all[i].hash).nonzeroBitCount <= 2 && abs($0.duration - all[i].duration) < 0.1
                && abs(m($0.stats.map(\.luma)) - m(s.map(\.luma))) < 4 }) {
                all[i].problem = "Isto kao \(all[j].url.lastPathComponent)"
            }
        }
    }
}
