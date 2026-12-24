import Foundation
import CoreGraphics

/// Screen zones for a 1080x1920 reel, measured from the two reference screenshots.
public enum Zones {
    public static let frame = CGSize(width: 1080, height: 1920)
    public static let fps = 30
    /// Nothing except background footage may leave this rectangle.
    public static let safe = CGRect(x: 150, y: 210, width: 780, height: 1390)
    public static let top = CGRect(x: 163, y: 223, width: 753, height: 191)
    public static let eyes = CGRect(x: 200, y: 617, width: 681, height: 101)
    /// "space on screen": captions while somebody talks to the camera.
    public static let text = CGRect(x: 160, y: 980, width: 759, height: 142)
    /// Dashed box at the bottom: inserts while talking, captions otherwise.
    public static let bottom = CGRect(x: 163, y: 1157, width: 753, height: 429)
    public static let maxSeconds = 180.0
}

public enum Tempo: String, Codable, CaseIterable, Identifiable {
    case mirno, opusteno, zivahno, brzo, energija
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .mirno: "Mirno"
        case .opusteno: "Opušteno"
        case .zivahno: "Živahno"
        case .brzo: "Brzo"
        case .energija: "Prati energiju"
        }
    }
    public var hint: String {
        switch self {
        case .mirno: "Novi kadar otprilike na 4 do 5 sekundi"
        case .opusteno: "Novi kadar otprilike na 2 do 3 sekunde"
        case .zivahno: "Novi kadar otprilike svake sekunde ili dve"
        case .brzo: "Novi kadar na svaki udarac muzike"
        case .energija: "Sporije u mirnom delu pesme, brže u refrenu"
        }
    }
    var beats: Int { switch self { case .mirno: 8; case .opusteno, .energija: 4; case .zivahno: 2; case .brzo: 1 } }
    /// Target shot length when speech, not music, decides the cuts.
    var speechSeconds: Double {
        switch self { case .mirno: 5; case .opusteno, .energija: 3.5; case .zivahno: 2.2; case .brzo: 1.4 }
    }
    /// One insert per this many seconds while somebody talks to the camera.
    var insertEvery: Double {
        switch self { case .mirno: 11; case .opusteno, .energija: 8; case .zivahno: 6; case .brzo: 4.5 }
    }
}

public enum CaptionStyle: String, Codable, CaseIterable, Identifiable {
    case phrase, twoLines
    public var id: String { rawValue }
    public var label: String { self == .phrase ? "2 do 4 reči" : "Dva reda" }
}

public enum MusicLevel: String, Codable, CaseIterable, Identifiable {
    case jedva, umerena, prisutna
    public var id: String { rawValue }
    public var label: String { switch self { case .jedva: "Jedva čujna"; case .umerena: "Umerena"; case .prisutna: "Prisutna" } }
    /// How far the music drops while somebody speaks.
    public var duckDb: Double { switch self { case .jedva: -20; case .umerena: -14; case .prisutna: -10 } }
}

public enum InsertStyle: String, Codable, CaseIterable, Identifiable {
    case box, full, mix
    public var id: String { rawValue }
    public var label: String { switch self { case .box: "U donjem okviru"; case .full: "Preko celog ekrana"; case .mix: "Naizmenično" } }
}

/// Ready-made starting points. A template changes only the choices it is about; colours and language stay.
public enum Template: String, CaseIterable, Identifiable {
    case putopis, saveti, prePosle, ponuda, izjava
    public var id: String { rawValue }
    public var label: String {
        switch self { case .putopis: "Putopis"; case .saveti: "Saveti"; case .prePosle: "Pre i posle"; case .ponuda: "Ponuda"; case .izjava: "Izjava klijenta" }
    }
    public var hint: String {
        switch self {
        case .putopis: "Kadrovi idu redom kojim su snimljeni i prate energiju pesme"
        case .saveti: "Živahan ritam, istaknute reči, zvučni efekti i završni kadar"
        case .prePosle: "Prva polovina „Pre“, druga „Posle“. Snimke stavi u podfoldere pre i posle"
        case .ponuda: "Smiren ritam, zvučni efekti i završni kadar sa pozivom"
        case .izjava: "Miran ritam, muzika jedva čujna, umeci preko celog ekrana"
        }
    }
    public func apply(to s: inout ReelSettings) {
        s.chronological = self == .putopis; s.beforeAfter = self == .prePosle
        s.sfx = self == .saveti || self == .ponuda; s.endCard = self != .putopis
        s.insertStyle = self == .putopis || self == .izjava ? .full : .box
        s.musicLevel = self == .izjava ? .jedva : .umerena
        switch self {
        case .putopis: s.tempo = .energija
        case .saveti: s.tempo = .zivahno; s.highlightWord = true
        case .prePosle, .ponuda: s.tempo = .opusteno
        case .izjava: s.tempo = .mirno
        }
    }
}

public struct ReelSettings: Codable, Equatable {
    public var language = "sr"
    public var captions = true
    public var captionStyle = CaptionStyle.phrase
    public var highlightWord = true
    public var accentHex = "#e08a4a"
    public var textHex = "#ffffff"
    public var font = "Helvetica Neue"
    public var fontStyle = "Bold"
    public var headline = ""
    public var showLogo = true

    public var tempo = Tempo.opusteno
    public var minShot = 0.5
    public var maxShot = 6.0
    public var fastStart = true
    public var variation = 0.25

    public var pauseSeconds = 0.6
    public var lengthWithoutVoice = 30.0

    public var musicLevel = MusicLevel.umerena
    /// Cut to the song, but leave it muted: it is added again inside Instagram.
    public var musicInInstagram = false
    /// nil = the app finds the strongest part.
    public var musicStart: Double?
    public var clipSound = false

    public var whiteBalance = true
    public var matchExposure = true
    public var cropLandscape = true
    public var photoMotion = true
    /// Names the speech model must spell exactly.
    public var glossary: [String] = []

    public var insertStyle = InsertStyle.box
    /// A small zoom on every second joint hides the jump in a shortened sentence.
    public var punchIn = true
    public var sfx = false
    public var endCard = false
    public var endText = "Prati za još"
    public var coverText = ""
    public var chronological = false
    public var beforeAfter = false
    /// Prefer footage that the last few reels did not show.
    public var avoidRecent = true

    public init() {}

    /// Files saved by an older version miss the newer fields; those keep their default.
    public init(from d: Decoder) throws {
        self.init()
        let c = try d.container(keyedBy: CodingKeys.self)
        func g<T: Decodable>(_ k: CodingKeys, _ v: inout T) { if let x = try? c.decodeIfPresent(T.self, forKey: k) { v = x } }
        g(.language, &language); g(.captions, &captions); g(.captionStyle, &captionStyle); g(.highlightWord, &highlightWord)
        g(.accentHex, &accentHex); g(.textHex, &textHex); g(.font, &font); g(.fontStyle, &fontStyle); g(.headline, &headline); g(.showLogo, &showLogo)
        g(.tempo, &tempo); g(.minShot, &minShot); g(.maxShot, &maxShot); g(.fastStart, &fastStart); g(.variation, &variation)
        g(.pauseSeconds, &pauseSeconds); g(.lengthWithoutVoice, &lengthWithoutVoice); g(.musicLevel, &musicLevel); g(.musicInInstagram, &musicInInstagram)
        musicStart = try? c.decodeIfPresent(Double.self, forKey: .musicStart)
        g(.clipSound, &clipSound); g(.whiteBalance, &whiteBalance); g(.matchExposure, &matchExposure); g(.cropLandscape, &cropLandscape); g(.photoMotion, &photoMotion)
        g(.glossary, &glossary); g(.insertStyle, &insertStyle); g(.punchIn, &punchIn); g(.sfx, &sfx); g(.endCard, &endCard); g(.endText, &endText)
        g(.coverText, &coverText); g(.chronological, &chronological); g(.beforeAfter, &beforeAfter); g(.avoidRecent, &avoidRecent)
    }

    /// What belongs to one reel and must not spread to the next one through a profile.
    public mutating func keepOwn(from o: ReelSettings) { headline = o.headline; musicStart = o.musicStart; coverText = o.coverText }
}

public struct Profile: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name: String
    public var settings: ReelSettings
    public init(name: String, settings: ReelSettings) { self.name = name; self.settings = settings }

    public static var defaults: [Profile] {
        var en = ReelSettings()
        en.language = "en"; en.endText = "Follow for more"; en.captionStyle = .phrase; en.accentHex = "#e08a4a"
        var sr = ReelSettings()
        sr.language = "sr"; sr.captionStyle = .twoLines; sr.highlightWord = false; sr.accentHex = "#b282ff"
        return [Profile(name: "Srpski", settings: sr), Profile(name: "Engleski", settings: en)]
    }
}

public enum MediaKind: String, Codable { case video, photo, audio }

public enum MediaRole: String, Codable, CaseIterable {
    case glas, muzika, kamera, kadrovi, logo
    public var label: String {
        switch self {
        case .glas: "Glas"; case .muzika: "Muzika"; case .kamera: "Priča u kameru"
        case .kadrovi: "Kadrovi"; case .logo: "Logo"
        }
    }
    /// What goes into the subfolder of this name.
    public var hint: String {
        switch self {
        case .glas: "snimljen glas bez slike"; case .muzika: "pesma"; case .kamera: "snimci na kojima neko priča u kameru"
        case .kadrovi: "svi ostali snimci i fotografije"; case .logo: "logo, najbolje PNG"
        }
    }
    public var icon: String {
        switch self { case .glas: "mic"; case .muzika: "music.note"; case .kamera: "person.crop.rectangle"; case .kadrovi: "film"; case .logo: "seal" }
    }
}

public struct FrameStat: Codable {
    public var time: Double
    public var luma: Double          // 0...255 mean
    public var clipped: Double       // share of pixels above 250
    public var sharpness: Double     // Laplacian variance at 320 px
    public var saturation: Double    // 0...1 mean
    public var neutralShare: Double  // share of near-grey pixels
    public var logRB: Double         // ln(R/B) of the near-grey pixels
    public var logG: Double          // ln(G/sqrt(RB)) of the near-grey pixels
    public var eyes: CGPoint?        // normalized, top-left origin
    public var focusX: Double        // normalized centre of attention
    public var motion: Double        // mean difference to the previous sample
}

public struct MediaAsset: Codable, Identifiable {
    public var id: String { url.path }
    public var url: URL
    public var kind: MediaKind
    public var role: MediaRole
    public var duration: Double
    public var width: Double
    public var height: Double
    public var hasAudio: Bool
    public var created: Date
    public var stats: [FrameStat] = []
    public var hash: UInt64 = 0
    /// Why the app switched this file off by itself; the user can switch it back on.
    public var problem: String?
    public var name: String { url.deletingPathExtension().lastPathComponent }
    /// The same file keeps this name on any Mac and in any folder.
    public var fingerprint: String {
        let n = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        return "\(url.lastPathComponent)|\(n)"
    }
    /// "pre" or "posle", from the subfolder or the file name.
    public var side: String? {
        let words = [url.deletingLastPathComponent().lastPathComponent.lowercased()] + name.lowercased().split { !$0.isLetter }.map(String.init)
        if words.contains(where: { ["posle", "after"].contains($0) }) { return "posle" }
        return words.contains { ["pre", "before"].contains($0) } ? "pre" : nil
    }
    public var isLandscape: Bool { width > height * 1.05 }

    public init(url: URL, kind: MediaKind, role: MediaRole, duration: Double, width: Double, height: Double,
                hasAudio: Bool, created: Date) {
        self.url = url; self.kind = kind; self.role = role; self.duration = duration
        self.width = width; self.height = height; self.hasAudio = hasAudio; self.created = created
    }
}

public struct Word: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var text: String
    public var start: Double
    public var end: Double
    public var file: Int            // index of the speech file
    public var cut = false          // removed from picture and sound
    public var hint: String?        // why the app suggests cutting it
    public init(text: String, start: Double, end: Double, file: Int) {
        self.text = text; self.start = start; self.end = end; self.file = file
    }
    var endsSentence: Bool { text.last.map { ".!?…".contains($0) } ?? false }
    var endsPhrase: Bool { text.last.map { ".!?…,;:".contains($0) } ?? false }
}

public extension String {
    /// Whether a word closes a thought with one of the marks. The full stop in "u 20. veku", "npr. more" or
    /// "U.N. expert" belongs to the word, which shows because a small letter follows.
    func closes(_ marks: String = ".!?…", before next: String?) -> Bool {
        guard let c = last, marks.contains(c) else { return false }
        guard c == ".", next?.first?.isLowercase == true else { return true }
        let w = dropLast().lowercased()
        return !(w.last?.isNumber == true || (w.contains(".") && !hasSuffix("..")) || ["npr", "tj", "tzv", "dr", "mr", "sv", "st", "vs"].contains(w))
    }
}

public struct RilsError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// One shot of a finished reel. Kept so that a single shot can change while the others stay.
public struct Pin: Codable, Equatable, Identifiable {
    public var id: Int { start * 2 + (insert ? 1 : 0) }
    public var start: Int, frames: Int
    public var file: String        // path of the asset
    public var sourceIn: Double?   // nil = the app picks the best stretch
    public var insert = false
    public var full = true
}

/// Everything the user chose for one folder. Saved as <folder>/auto-rils/rils.json.
public struct ReelProject: Codable, Identifiable, Equatable {
    public var id: String { folder.path }
    public var folder: URL
    public var profile: String
    public var settings: ReelSettings
    public var disabled: Set<String> = []
    public var enabledAnyway: Set<String> = []
    public var noWhiteBalance: Set<String> = []
    public var words: [Word]?
    public var transcribedFiles: [String] = []
    public var pins: [Pin] = []
    /// Which take (0 = A, 1 = B, 2 = C) the pins belong to.
    public var pinVariant = 0

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        folder = try c.decode(URL.self, forKey: .folder); profile = try c.decode(String.self, forKey: .profile)
        settings = try c.decode(ReelSettings.self, forKey: .settings)
        disabled = (try? c.decode(Set<String>.self, forKey: .disabled)) ?? []; enabledAnyway = (try? c.decode(Set<String>.self, forKey: .enabledAnyway)) ?? []
        noWhiteBalance = (try? c.decode(Set<String>.self, forKey: .noWhiteBalance)) ?? []
        words = try? c.decodeIfPresent([Word].self, forKey: .words)
        transcribedFiles = (try? c.decode([String].self, forKey: .transcribedFiles)) ?? []; pins = (try? c.decode([Pin].self, forKey: .pins)) ?? []
        pinVariant = (try? c.decode(Int.self, forKey: .pinVariant)) ?? 0
    }

    public init(folder: URL, profile: Profile) {
        self.folder = folder; self.profile = profile.name; self.settings = profile.settings
    }
    public var workFolder: URL { folder.appendingPathComponent("auto-rils") }

    public func isOn(_ a: MediaAsset) -> Bool {
        if disabled.contains(a.id) { return false }
        return a.problem == nil || enabledAnyway.contains(a.id)
    }
    public func save() throws {
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: workFolder.appendingPathComponent("rils.json"), options: .atomic)
    }
    public static func load(folder: URL) -> ReelProject? {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("auto-rils/rils.json")),
              var p = try? JSONDecoder().decode(ReelProject.self, from: d) else { return nil }
        p.folder = folder // the folder may have been moved or copied to another Mac
        return p
    }
}

public enum AppFolders {
    public static var support: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Auto Rils")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    public static func loadProfiles() -> [Profile] {
        guard let d = try? Data(contentsOf: support.appendingPathComponent("profiles.json")),
              let p = try? JSONDecoder().decode([Profile].self, from: d), !p.isEmpty else { return Profile.defaults }
        return p
    }
    public static func saveProfiles(_ p: [Profile]) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(p).write(to: support.appendingPathComponent("profiles.json"), options: .atomic)
    }
}
