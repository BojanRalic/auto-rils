import SwiftUI
import AutoRilsCore

enum Phase: Equatable {
    case scanning(Double), ready, working(String, Double?), failed(String)
    var busy: Bool { switch self { case .scanning, .working: true; default: false } }
}

typealias Made = ReelBuilder.Result

@MainActor final class Reel: ObservableObject, Identifiable {
    let id = UUID()
    @Published var project: ReelProject { didSet { scheduleSave() } }
    @Published var assets: [MediaAsset] = []
    @Published var phase = Phase.scanning(0)
    @Published var results: [Made] = [] { didSet { scheduleSave() } }
    @Published var chosen = 0
    @Published private(set) var onlyVideo = false
    /// Footage that another recent reel already shows: asset id to reel name.
    @Published var usedIn: [String: String] = [:]
    /// The choices behind the current result; anything different asks for a new version.
    @Published private var made: ReelProject?
    private var seen: String?, waiting: String?
    private var task: Task<Void, Never>?
    private var saving: Task<Void, Never>?

    init(_ p: ReelProject) {
        project = p
        reload()
    }
    /// Reads the results again, also after unneeded files were deleted. A reel kept only as a video has nothing to open.
    func reload() {
        onlyVideo = ReelStorage.onlyVideo(project.folder)
        guard !onlyVideo else { results = []; made = nil; return }
        if let d = try? Data(contentsOf: Self.resultFile(project)), let r = try? JSONDecoder().decode([Made].self, from: d) {
            results = r.filter { FileManager.default.fileExists(atPath: $0.url.path) }
            for i in results.indices where results[i].preview.map({ !FileManager.default.fileExists(atPath: $0.path) }) == true { results[i].preview = nil }
            made = project
        }
    }
    static func resultFile(_ p: ReelProject) -> URL { p.workFolder.appendingPathComponent("rezultat.json") }

    var name: String { project.folder.lastPathComponent }
    var speech: [MediaAsset] { Pipeline.speechFiles(assets, project) }
    var needsTranscript: Bool { Pipeline.needsTranscript(assets, project) }
    var talking: Bool { speech.first?.role == .kamera }
    var hasMusic: Bool { assets.contains { $0.role == .muzika && project.isOn($0) } }
    var footage: [MediaAsset] { assets.filter { $0.role == .kadrovi && project.isOn($0) } }
    var canMake: Bool { !phase.busy && !needsTranscript && (!footage.isEmpty || talking) }
    var result: Made? { results.indices.contains(chosen) ? results[chosen] : results.first }
    var changed: Bool { result == nil || made != project }

    /// Typing changes the project many times a second; write it once the user stops.
    private func scheduleSave() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }
    /// For a reel whose folder is being deleted: a late save would make the folder again.
    func forget() { cancel(); saving?.cancel(); gone = true }
    private var gone = false
    func save() {
        guard !gone else { return }
        try? project.save()
        if !results.isEmpty { try? JSONEncoder().encode(results).write(to: Self.resultFile(project), options: .atomic) }
    }

    /// Runs one job at a time and keeps the Mac awake until it ends.
    @discardableResult private func start(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let t = Task {
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Auto Rils")
            await work()
            ProcessInfo.processInfo.endActivity(awake)
        }
        task = t; return t
    }

    func scan() {
        task?.cancel()
        phase = .scanning(0)
        let folder = project.folder
        seen = MediaScanner.signature(of: folder); waiting = nil
        task = Task {
            do {
                let found = try await MediaScanner.scan(folder: folder) { _, p in Task { @MainActor in if case .scanning = self.phase { self.phase = .scanning(p) } } }
                assets = found; phase = .ready; refreshUse()
            } catch is CancellationError {} catch { phase = .failed(error.localizedDescription) }
        }
    }
    /// Called every two seconds for the open reel. Scans once new files stop growing, so half-copied clips are left alone.
    func watch() async {
        guard !phase.busy, let seen else { return }
        let folder = project.folder, now = await Task.detached { MediaScanner.signature(of: folder) }.value
        guard !phase.busy, now != seen else { waiting = nil; return }
        if now == waiting { scan() } else { waiting = now }
    }
    func refreshUse() {
        let old = History.recent(besides: project.folder)
        usedIn = old.isEmpty ? [:] : Dictionary(assets.compactMap { a in old[a.fingerprint].map { (a.id, $0) } }, uniquingKeysWith: { x, _ in x })
    }

    @discardableResult func transcribe() -> Task<Void, Never> { start { await self.runTranscribe() } }
    private func runTranscribe() async {
        var p = project
        phase = .working("Prepoznajem govor", nil)
        do {
            try await Pipeline.transcribe(assets, &p) { t in Task { @MainActor in if self.phase.busy { self.phase = .working(t, nil) } } }
            project.words = p.words; project.transcribedFiles = p.transcribedFiles
            phase = .ready
        } catch is CancellationError { phase = .ready } catch { phase = .failed(error.localizedDescription) }
    }

    @discardableResult func make(three: Bool = false) -> Task<Void, Never> { start { await self.runMake(three: three) } }
    private func runMake(three: Bool) async {
        phase = .working("Počinjem", 0)
        let a = assets, p = project, variant = result?.variant ?? 0, letter = result?.letter ?? ""
        try? p.save()
        let report: (String, Double) -> Void = { t, v in Task { @MainActor in if self.phase.busy { self.phase = .working(t, v * 0.7) } } }
        let job = Task.detached(priority: .userInitiated) {
            three ? try Pipeline.variants(a, p, progress: report) : [try Pipeline.make(a, p, variant: variant, letter: letter, progress: report)]
        }
        do {
            var new = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            onlyVideo = false
            for i in new.indices {
                phase = .working(new.count > 1 ? "Verzija \(new[i].letter): brzi pregled i kontrola" : "Pravim brzi pregled i proveravam ga", 0.7 + 0.3 * Double(i) / Double(new.count))
                guard let r = await previewed(new[i]) else { break }
                new[i] = r
            }
            if three { results = new; chosen = 0 }
            else if let i = results.firstIndex(where: { $0.id == result?.id }) { results[i] = new[0] }
            else { results = new; chosen = 0 }
            // Replaced shots stay replaced in later versions, unless the rhythm changed underneath them.
            if !p.pins.isEmpty, project.pins == p.pins, let r = results.first(where: { $0.variant == p.pinVariant }) {
                project.pins = r.pins.map(\.start) == p.pins.map(\.start) ? r.pins : []
            }
            var now = p; now.pins = project.pins; made = now
            phase = .ready
        } catch is CancellationError { phase = .ready } catch { phase = .failed(error.localizedDescription) }
    }
    func cancel() { task?.cancel() }

    /// Renders and checks the preview. The project itself is finished by then, so a failure is only a note; nil means cancelled.
    private func previewed(_ r: Made) async -> Made? {
        var out = r
        do {
            let v = try await Preview.render(r.url)
            out.notes = try await Task.detached { try Preview.check(v, expected: r.seconds, silent: r.silent) }.value
            out.preview = v
        } catch is CancellationError { return nil } catch { out.notes = [error.localizedDescription] }
        return out
    }
    func makePreview() {
        guard let r = result else { return }
        phase = .working("Pravim brzi pregled i proveravam ga", nil)
        start {
            if let new = await self.previewed(r), let i = self.results.firstIndex(where: { $0.id == r.id }) { self.results[i] = new }
            self.phase = .ready
        }
    }

    // MARK: Replacing one shot

    /// The shots of the chosen result with replacements that wait for the next version.
    var pins: [Pin] {
        guard let r = result else { return [] }
        return !project.pins.isEmpty && project.pinVariant == r.variant ? project.pins : r.pins
    }
    func isReplaced(_ p: Pin) -> Bool { !(result?.pins.contains { $0.id == p.id && $0.file == p.file } ?? true) }
    func candidates(for p: Pin) -> [MediaAsset] {
        let side = project.settings.beforeAfter ? assets.first { $0.id == p.file }?.side : nil
        return footage.filter { $0.id != p.file && ($0.kind == .photo || Int($0.duration * 30) > p.frames) && (side == nil || $0.side == side) }
    }
    func swap(_ p: Pin, to a: MediaAsset?) {
        var all = pins
        guard let r = result, let i = all.firstIndex(where: { $0.id == p.id }) else { return }
        let list = candidates(for: p), inUse = Set(all.map(\.file))
        guard let new = a ?? list.first(where: { !inUse.contains($0.id) && usedIn[$0.id] == nil }) ?? list.first(where: { !inUse.contains($0.id) }) ?? list.randomElement() else { return }
        all[i].file = new.id; all[i].sourceIn = nil
        project.pinVariant = r.variant; project.pins = all
    }
}

enum FilmCraftApp {
    static var url: URL? {
        [URL(fileURLWithPath: "/Applications/FilmCraft.app"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/FilmCraft.app")]
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
    /// FilmCraft refuses documents sent by other apps, so the project goes in as a launch argument.
    /// --no-recover skips its question about older unsaved work; that work stays under File > Recover.
    static func open(_ project: URL) {
        guard let app = url else { NSWorkspace.shared.activateFileViewerSelecting([project]); return }
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true
        c.arguments = ["--no-recover", project.path]
        NSWorkspace.shared.openApplication(at: app, configuration: c, completionHandler: nil)
    }
}

@MainActor final class Store: ObservableObject {
    @Published var reels: [Reel] = []
    @Published var selection: UUID?
    @Published var profiles = AppFolders.loadProfiles() { didSet { try? AppFolders.saveProfiles(profiles) } }
    @Published private(set) var hasLarge = SpeechModel.large.installed
    @Published var download: Double?
    @AppStorage(SpeechModel.largeKey) var useLarge = true
    @Published var message: String?
    @Published var naming = false           // the "Novi rils" sheet
    /// Where new reel folders go; stays the same until the user picks another place.
    @AppStorage("reelsHome") private var homePath = ""
    static let defaultHome = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Rilsovi")
    var home: URL { homePath.isEmpty ? Self.defaultHome : URL(fileURLWithPath: homePath) }
    @AppStorage("lastProfile") var lastProfile = ""
    private var batch: Task<Void, Never>?
    @Published var batching = false
    @AppStorage("skipReview") var skipReview = false

    init() {
        for path in UserDefaults.standard.stringArray(forKey: "folders") ?? [] where FileManager.default.fileExists(atPath: path) {
            add(URL(fileURLWithPath: path), remember: false)
        }
        selection = reels.first?.id
    }
    var current: Reel? { reels.first { $0.id == selection } }

    private func remember() { UserDefaults.standard.set(reels.map(\.project.folder.path), forKey: "folders") }

    /// A folder that holds several reel folders adds each of them.
    func add(_ folder: URL, remember keep: Bool = true) {
        let inside = MediaScanner.reels(in: folder)
        if inside.count == 1 { addOne(inside[0], remember: keep) } else { inside.forEach { addOne($0, remember: keep) } }
    }
    private func addOne(_ folder: URL, remember keep: Bool) {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &dir), dir.boolValue else { message = "Izaberi folder, ne pojedinačan fajl."; return }
        if let old = reels.first(where: { $0.project.folder.standardizedFileURL == folder.standardizedFileURL }) { selection = old.id; return }
        let profile = profiles.first { $0.name == lastProfile } ?? profiles[0]
        let r = Reel(ReelProject.load(folder: folder) ?? ReelProject(folder: folder, profile: profile))
        reels.append(r); selection = r.id
        if keep { remember() }
        r.scan()
    }
    func pickHome() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Izaberi"; p.message = "Izaberi gde se prave folderi za nove rilsove."; p.directoryURL = home
        if p.runModal() == .OK, let u = p.url { homePath = u.path }
    }
    /// Makes the folder with all subfolders, adds the reel and opens the folder, ready for files.
    func create(_ name: String) throws {
        guard homePath.isEmpty || FileManager.default.fileExists(atPath: home.path) else {
            throw RilsError("Sačuvano mesto više ne postoji ili disk nije priključen. Izaberi drugo mesto.")
        }
        let folder = try MediaScanner.createReel(named: name, in: home)
        addOne(folder, remember: true)
        NSWorkspace.shared.open(folder)
    }
    func pick() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true; p.canCreateDirectories = true
        p.prompt = "Dodaj"; p.message = "Izaberi jedan ili više foldera sa materijalom."
        if p.runModal() == .OK { p.urls.forEach { add($0) } }
    }
    /// Only leaves the list; the folder and its files stay where they are.
    func remove(_ r: Reel) { r.cancel(); reels.removeAll { $0.id == r.id }; if selection == r.id { selection = reels.first?.id }; remember() }

    func apply(_ profile: Profile, to r: Reel) {
        lastProfile = profile.name
        var s = profile.settings; s.keepOwn(from: r.project.settings)
        r.project.profile = profile.name; r.project.settings = s
    }
    /// A reel from another Mac may name a profile that does not exist here; saving creates it.
    func saveAsDefault(_ r: Reel) {
        var s = r.project.settings; s.keepOwn(from: ReelSettings())
        if let i = profiles.firstIndex(where: { $0.name == r.project.profile }) { profiles[i].settings = s }
        else { profiles.append(Profile(name: r.project.profile, settings: s)) }
    }
    func downloadLarge() {
        guard download == nil else { return }
        download = 0
        Task {
            do { try await SpeechModel.downloadLarge { v in Task { @MainActor in if self.download != nil { self.download = v } } }; hasLarge = true; useLarge = true }
            catch { message = error.localizedDescription }
            download = nil
        }
    }
    func deleteLarge() {
        do { try SpeechModel.deleteLarge() } catch { message = "Model nije obrisan. Pokušaj ponovo." }
        hasLarge = SpeechModel.large.installed
    }
    /// Reels with new speech stop after recognition so a person can check the text, unless the user chose not to wait.
    func makeAll() {
        batching = true
        batch = Task {
            func finish(_ t: Task<Void, Never>) async { await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() } }
            for r in reels where !Task.isCancelled && !r.phase.busy {
                var fresh = false
                if r.needsTranscript { await finish(r.transcribe()); fresh = true }
                if !Task.isCancelled, r.canMake, r.changed, !fresh || skipReview { await finish(r.make()) }
            }
            batching = false
        }
    }
    func stopAll() { batch?.cancel() }
    func saveAll() { reels.forEach { $0.save() } }
}
