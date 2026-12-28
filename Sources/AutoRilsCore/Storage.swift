import Foundation

/// How much room one reel takes, and which of its files can go once the reel is finished.
///
/// Files the user put in are never on the list. In a reel made here everything in "kadrovi" is an original; a reel put together
/// by the "rils-montaza" skill has cuttings there instead, and only those that "isecci.json" names as cut from another file may go.
/// Projects and texts always stay: they take next to nothing, and the version numbers go on from them.
public struct ReelStorage: Identifiable, Sendable {
    public enum Mode: String, Codable, Sendable { case extra = "visak", videoOnly = "video", all = "sve" }
    public enum Kind: String, CaseIterable, Sendable {
        case processing = "Ranija obrada titla, zvuka i slike", cuts = "Isečeni kadrovi", exports = "Izvezeni videi ranijih verzija", checks = "Pregledi i slike za proveru"
    }
    public struct Item: Sendable, Equatable { public var path: String, bytes: Int64, changed: Date, kind: Kind }

    public var id: String { folder.path }
    public var folder: URL
    public var total: Int64 = 0
    /// The last exported video. Without one the reel is not finished and nothing may be deleted.
    public var video: URL?
    public var rendered: Date?
    /// Not needed by the last version.
    public var extra: [Item] = []
    /// Needed only to change the reel again.
    public var working: [Item] = []
    public var extraBytes: Int64 { extra.reduce(0) { $0 + $1.bytes } }
    public var workingBytes: Int64 { working.reduce(0) { $0 + $1.bytes } }
    public func items(_ m: Mode) -> [Item] { m == .extra ? extra : extra + working }
    /// What the user put into the reel folder and what may be the only copy. Deleting everything can leave it where it is.
    public var originals: [String] = []
    public var originalBytes: Int64 = 0
    /// Copies of the exported videos in "Gotovi videi", with their captions.
    public var finished: [URL] = []
    public var finishedBytes: Int64 = 0
    public var videoBytes: Int64 = 0
    public func allBytes(keepOriginals: Bool) -> Int64 { total + finishedBytes - (keepOriginals ? originalBytes : 0) }

    static let videos: Set = ["mp4", "mov", "m4v"], media = videos.union(["wav", "mp3", "m4a", "aac", "aif", "aiff", "jpg", "jpeg", "png", "heic", "tif", "tiff"])

    public static func isReel(_ folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("auto-rils/rils.json").path) }

    public static func measure(_ folder: URL) throws -> ReelStorage {
        let fm = FileManager.default, work = folder.appendingPathComponent("auto-rils")
        var r = ReelStorage(folder: folder)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var files: [(path: String, url: URL, bytes: Int64, changed: Date)] = []
        guard let all = fm.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return r }
        while let u = all.nextObject() as? URL {
            let v = try u.resourceValues(forKeys: keys)
            guard v.isRegularFile == true else { continue }
            files.append((u.pathComponents.suffix(all.level).joined(separator: "/"), u, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast))
        }
        r.total = files.reduce(0) { $0 + $1.bytes }

        // The last exported video stays, and so does the one that was approved, when they are not the same.
        func parts(_ p: String) -> [String] { p.components(separatedBy: "/") }
        func ext(_ p: String) -> String { (p as NSString).pathExtension.lowercased() }
        let exports = files.filter { videos.contains(ext($0.path)) && ($0.path.hasPrefix("auto-rils/izvoz/") || (parts($0.path).count == 2 && $0.path.hasPrefix("auto-rils/"))) }

        // Only what the list of cuttings names, and only when it was cut from another file.
        struct Cut: Decodable { var file: String, path: String }
        let list = work.appendingPathComponent("isecci.json"), skill = fm.fileExists(atPath: list.path)
        let cuts = Set((skill ? (try? JSONDecoder().decode([Cut].self, from: Data(contentsOf: list))) ?? [] : []).filter { $0.file != $0.path }.map { "kadrovi/" + ($0.file as NSString).lastPathComponent.precomposedStringWithCanonicalMapping })

        // Without the list everything outside of our own folder is the user's. With it, only footage that is not a cutting speaks for originals.
        let own = files.filter { f in
            let top = parts(f.path)[0]
            return top != "auto-rils" && (!skill || (top != "dorada" && media.contains(ext(f.path)) && !cuts.contains(f.path.precomposedStringWithCanonicalMapping)))
        }
        if !skill || own.contains(where: { !["glas", "glas-original", "muzika", "logo", "font"].contains(parts($0.path)[0]) }) {
            r.originals = own.map(\.path); r.originalBytes = own.reduce(0) { $0 + $1.bytes }
        }
        let shelf = folder.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Gotovi videi")
        for u in (try? fm.contentsOfDirectory(at: shelf, includingPropertiesForKeys: [.fileSizeKey])) ?? [] where videos.contains(ext(u.path)) {
            let n = Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? -1), name = u.deletingPathExtension().lastPathComponent
            guard exports.contains(where: { $0.bytes == n && name.hasPrefix((($0.path as NSString).lastPathComponent as NSString).deletingPathExtension) }) else { continue }
            r.finished.append(u); r.finishedBytes += n
            let caption = shelf.appendingPathComponent(name + "-opis.txt")
            if fm.fileExists(atPath: caption.path) { r.finished.append(caption) }
        }

        guard let last = exports.max(by: { $0.changed < $1.changed }) else { return r }
        r.video = last.url; r.rendered = last.changed; r.videoBytes = last.bytes
        var kept: Set = [last.path]
        if let d = try? Data(contentsOf: work.appendingPathComponent("gotovo.json")), let name = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["video"] as? String {
            kept.formUnion(exports.filter { same(($0.path as NSString).lastPathComponent, name) }.map(\.path))
        }

        // Every project that may still be opened: those of the kept videos, the newest one and those the app shows.
        let projects = files.filter { ext($0.path) == "fcproj" && parts($0.path).count == 2 && $0.path.hasPrefix("auto-rils/") }
        func stem(_ p: String) -> String { ((p as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping }
        let shown = Set(((try? Data(contentsOf: work.appendingPathComponent("rezultat.json"))).flatMap { try? JSONDecoder().decode([ReelBuilder.Result].self, from: $0) } ?? []).map { stem($0.url.path) })
        let newest = projects.max { $0.changed < $1.changed }?.path
        let open = projects.filter { p in p.path == newest || shown.contains(stem(p.path)) || kept.contains { stem($0) == stem(p.path) || stem($0).hasPrefix(stem(p.path) + " izvoz ") } }
        var used: Set<String> = []
        for p in open { used.formUnion(try references(p.url)) }

        if skill, !open.isEmpty, files.contains(where: { cuts.contains($0.path.precomposedStringWithCanonicalMapping) }), used.isDisjoint(with: cuts) {
            throw RilsError("Projekat poslednje verzije ne pominje nijedan kadar, pa ne mogu sigurno da odredim šta je višak.")
        }

        for f in files where media.contains(ext(f.path)) && !kept.contains(f.path) {
            let top = parts(f.path)[0], name = f.path.precomposedStringWithCanonicalMapping, kind: Kind
            if top == "auto-rils" { kind = exports.contains { $0.path == f.path } ? .exports : .checks }
            else if top == "dorada", skill { kind = .processing }
            else if cuts.contains(name) { kind = .cuts }
            else { continue }
            let item = Item(path: f.path, bytes: f.bytes, changed: f.changed, kind: kind)
            // Covers and the small preview of an open version belong to it.
            let own = open.contains { stem(f.path).hasPrefix(stem($0.path) + "-") }
            if f.path.hasPrefix("auto-rils/naslovne/"), own { continue }
            if used.contains(name) || (own && f.path.hasPrefix("auto-rils/pregledi/")) { r.working.append(item) } else { r.extra.append(item) }
        }
        return r
    }
    private static func same(_ a: String, _ b: String) -> Bool { a.precomposedStringWithCanonicalMapping == b.precomposedStringWithCanonicalMapping }

    /// Paths a project points to, shortened to their last two, three and four parts, so a reel that was moved is still understood.
    static func references(_ project: URL) throws -> Set<String> {
        var out: Set<String> = []
        func walk(_ x: Any) {
            if let d = x as? [String: Any] { d.values.forEach(walk) }
            else if let a = x as? [Any] { a.forEach(walk) }
            else if let s = x as? String, s.contains("/") {
                let p = (s.hasPrefix("file://") ? URL(string: s)?.path ?? s : s).precomposedStringWithCanonicalMapping.components(separatedBy: "/")
                for n in 2...4 where p.count >= n { out.insert(p.suffix(n).joined(separator: "/")) }
            }
        }
        guard let d = try? Data(contentsOf: project), let j = try? JSONSerialization.jsonObject(with: d) else { throw RilsError("Projekat „\(project.lastPathComponent)“ ne može da se pročita, pa ništa nije obrisano.") }
        walk(j); return out
    }

    // MARK: Deleting

    /// What was deleted is written down, so a backup of the reel does not bring it back.
    struct Record: Codable {
        struct File: Codable { var ime: String, bajtova: Int64, izmenjen: Double }
        var dan: Double, nacin: Mode, fajlovi: [File]
    }
    static func recordFile(_ folder: URL) -> URL { folder.appendingPathComponent("auto-rils/ocisceno.json") }
    static func record(_ folder: URL) -> Record? { (try? Data(contentsOf: recordFile(folder))).flatMap { try? JSONDecoder().decode(Record.self, from: $0) } }

    /// True while a reel is only a finished video: its cuttings are gone and no newer version has been made.
    public static func onlyVideo(_ folder: URL) -> Bool {
        guard let r = record(folder), r.nacin == .videoOnly else { return false }
        let all = (try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("auto-rils"), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return !all.contains { $0.pathExtension == "fcproj" && ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast).timeIntervalSince1970 > r.dan }
    }

    /// Reels that were deleted whole, kept next to them in a Rils environment, so a backup does not bring them back.
    struct Deleted: Codable { var dan: Double, ostaje: [String], gotovi: [String] }
    static func deletedFile(_ folder: URL) -> URL? {
        let place = folder.deletingLastPathComponent()
        let base = [place.deletingLastPathComponent(), place.deletingLastPathComponent().deletingLastPathComponent()].contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent("rils-disk").path) }
        return base ? place.appendingPathComponent(".obrisani-rilsovi.json") : nil
    }

    /// Moves the whole reel to the Trash, with its copies in "Gotovi videi". Everything goes back if any step fails.
    @discardableResult public func deleteAll(keepOriginals: Bool, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> Int64 {
        let fm = FileManager.default, now = try Self.measure(folder), keep = keepOriginals ? now.originals : []
        guard Self.isReel(folder) else { throw RilsError("Ovo nije folder rilsa.") }
        let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd HHmmss"
        let box = folder.deletingLastPathComponent().appendingPathComponent("Auto Rils obrisan \(folder.lastPathComponent) \(day.string(from: .now))"), inside = box.appendingPathComponent(folder.lastPathComponent)
        var done: [(from: URL, to: URL)] = []
        func move(_ from: URL, _ to: URL) throws {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: from, to: to); done.append((from, to))
        }
        do {
            if keep.isEmpty { try move(folder, inside) }
            else {
                // The user's own files are never touched, not even for a moment.
                let stay = Set(keep)
                var rest: [(URL, String)] = [], found = Set<String>()
                guard let all = fm.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else { throw RilsError("Folder rilsa ne može da se pročita.") }
                while let u = all.nextObject() as? URL {
                    if (try u.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true { continue }
                    // By depth, because the enumerator may spell the folder itself differently (/var and /private/var).
                    let rel = u.pathComponents.suffix(all.level).joined(separator: "/")
                    if stay.contains(rel) { found.insert(rel) } else { rest.append((u, rel)) }
                }
                guard found == stay else { throw RilsError("Neki od fajlova koje treba zadržati nisu pronađeni.") }
                for (u, rel) in rest { try move(u, inside.appendingPathComponent(rel)) }
            }
            for u in now.finished { try move(u, box.appendingPathComponent("Gotovi videi/\(u.lastPathComponent)")) }
            try trash(box)
        } catch {
            for m in done.reversed() { try? fm.createDirectory(at: m.from.deletingLastPathComponent(), withIntermediateDirectories: true); try? fm.moveItem(at: m.to, to: m.from) }
            if done.allSatisfy({ fm.fileExists(atPath: $0.from.path) }) { try? fm.removeItem(at: box) }
            throw RilsError("Rils nije obrisan, sve je ostalo na svom mestu. \(error.localizedDescription)")
        }
        if !keep.isEmpty { Self.removeEmpty(folder.appendingPathComponent("auto-rils")); Self.removeEmpty(folder.appendingPathComponent("dorada")) }
        if let f = Self.deletedFile(folder) {
            var all = (try? Data(contentsOf: f)).flatMap { try? JSONDecoder().decode([String: Deleted].self, from: $0) } ?? [:]
            all[folder.lastPathComponent] = Deleted(dan: Date.now.timeIntervalSince1970, ostaje: keep, gotovi: now.finished.map(\.lastPathComponent))
            // The reel is already gone. Without the note a backup may bring it back, which loses nothing.
            try? JSONEncoder().encode(all).write(to: f, options: .atomic)
        }
        return now.allBytes(keepOriginals: keepOriginals)
    }
    /// Removes a folder in which only empty folders are left.
    private static func removeEmpty(_ dir: URL) {
        let fm = FileManager.default
        let left = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey])?.compactMap { $0 as? URL } ?? []
        if left.allSatisfy({ (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }) { try? fm.removeItem(at: dir) }
    }

    /// Moves what the user saw on the list to the Trash, as one folder. Everything goes back if any step fails.
    @discardableResult public func clean(_ mode: Mode, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> Int64 {
        let fm = FileManager.default, now = try Self.measure(folder), allowed = now.items(mode), list = items(mode).filter(allowed.contains)
        guard now.video != nil, !list.isEmpty else { return 0 }
        let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd HHmmss"
        let box = folder.appendingPathComponent("auto-rils/Auto Rils višak \(folder.lastPathComponent) \(day.string(from: .now))")
        var done: [(from: URL, to: URL)] = []
        do {
            for i in list {
                let from = folder.appendingPathComponent(i.path), to = box.appendingPathComponent(i.path)
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: from, to: to); done.append((from, to))
            }
            try trash(box)
        } catch {
            for m in done.reversed() { try? fm.moveItem(at: m.to, to: m.from) }
            if done.allSatisfy({ fm.fileExists(atPath: $0.from.path) }) { try? fm.removeItem(at: box) }
            throw RilsError("Višak nije obrisan, sve je ostalo na svom mestu. \(error.localizedDescription)")
        }
        let names = Set(list.map(\.path)), old = Self.record(folder)
        let files = (old?.fajlovi ?? []).filter { !names.contains($0.ime) } + list.map { Record.File(ime: $0.path, bajtova: $0.bytes, izmenjen: $0.changed.timeIntervalSince1970) }
        try JSONEncoder().encode(Record(dan: Date.now.timeIntervalSince1970, nacin: mode, fajlovi: files)).write(to: Self.recordFile(folder), options: .atomic)
        return list.reduce(0) { $0 + $1.bytes }
    }
}
