import SwiftUI
import AutoRilsCore

/// Every reel this app or the "rils-montaza" skill has made, from all the places where they are kept.
@MainActor final class StorageModel: ObservableObject {
    @Published var reels: [ReelStorage] = []
    @Published var loading = false
    @Published var asked: ReelStorage?
    @Published var problem: String?
    @Published var freed: Int64 = 0
    /// The skill starts the app with the reel that was just approved, so the question comes up by itself.
    private var approved = ProcessInfo.processInfo.environment["AUTO_RILS_PROSTOR"].map { URL(fileURLWithPath: $0).standardizedFileURL.path }

    func load(_ store: Store) async {
        guard !loading else { return }
        loading = true; defer { loading = false }
        let known = store.reels.map(\.project.folder), base = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        var places = [store.home] + known.map { $0.deletingLastPathComponent() } + ["Rilsovi", "Claude-AI/Rilsovi"].map { base.appendingPathComponent($0) }
        places += [movies.appendingPathComponent("Rils/Claude-AI/Rilsovi"), URL(fileURLWithPath: "/Volumes/Rils/Claude-AI/Rilsovi")]
        if let approved { places.append(URL(fileURLWithPath: approved).deletingLastPathComponent()) }
        let search = places
        let (found, bad) = await Task.detached(priority: .userInitiated) { () -> ([ReelStorage], [String]) in
            var seen: Set<String> = [], out: [ReelStorage] = [], bad: [String] = []
            for f in known + search.flatMap(MediaScanner.reels) where ReelStorage.isReel(f) && seen.insert(f.resolvingSymlinksInPath().path).inserted {
                do { out.append(try ReelStorage.measure(f)) } catch { bad.append("\(f.lastPathComponent): \(error.localizedDescription)") }
            }
            return (out.sorted { $0.extraBytes > $1.extraBytes }, bad)
        }.value
        reels = found
        if !bad.isEmpty { problem = bad.joined(separator: "\n") }
        if let a = approved { approved = nil; asked = found.first { $0.folder.standardizedFileURL.path == a && !$0.items(.videoOnly).isEmpty } }
    }
    func clean(_ r: ReelStorage, _ mode: ReelStorage.Mode, keepOriginals: Bool, _ store: Store) async {
        let open = store.reels.first { $0.project.folder.standardizedFileURL == r.folder.standardizedFileURL }
        if open?.phase.busy == true { problem = "Program upravo radi na ovom rilsu. Sačekaj da završi."; return }
        if NSWorkspace.shared.runningApplications.contains(where: { $0.localizedName == "FilmCraft" }) { problem = "FilmCraft je otvoren i možda koristi ove fajlove. Sačuvaj projekat, zatvori FilmCraft, pa ponovi."; return }
        if mode == .all, let open { open.forget(); store.remove(open) }
        do {
            freed += try await Task.detached { mode == .all ? try r.deleteAll(keepOriginals: keepOriginals) : try r.clean(mode) }.value
            if mode != .all { open?.reload() }
        } catch {
            problem = error.localizedDescription
            if mode == .all, open != nil { store.add(r.folder) }
        }
        await load(store)
    }
}

struct StorageView: View {
    @EnvironmentObject var store: Store
    @StateObject private var model = StorageModel()
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Heading("Prostor", summary)
                if model.freed > 0 {
                    Label("U Trash je premešteno \(model.freed.size). Prostor se oslobodi kad isprazniš Trash.", systemImage: "checkmark.circle.fill").foregroundStyle(Color.good)
                }
            }.padding(20)
            Divider()
            if model.reels.isEmpty {
                if model.loading { ProgressView("Merim rilsove").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { EmptyNotice(title: "Još nema rilsova", icon: "internaldrive", text: "Ovde se vidi koliko prostora zauzima svaki rils i koliko od toga može da se obriše.") {} }
            } else {
                List {
                    ForEach(places, id: \.self) { p in
                        Section(p) { ForEach(model.reels.filter { place($0) == p }) { r in StorageRow(reel: r) { model.asked = r } } }
                    }
                }.listStyle(.inset)
            }
            Divider()
            Label("Ništa se ne briše dok ne potvrdiš. Snimci van foldera rilsa se nikad ne diraju.", systemImage: "lock").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(minWidth: 620, minHeight: 380)
        .task { await model.load(store) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if model.asked == nil { Task { await model.load(store) } } }
        .sheet(item: $model.asked) { r in CleanSheet(reel: r) { m, keep in Task { await model.clean(r, m, keepOriginals: keep, store) } } }
        .alert("Prostor", isPresented: .init(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) { Button("U redu") {} } message: { Text(model.problem ?? "") }
    }
    private var summary: String {
        guard !model.reels.isEmpty else { return "Koliko zauzima svaki rils i šta može da se obriše." }
        let all = model.reels.reduce(0) { $0 + $1.total }, extra = model.reels.reduce(0) { $0 + $1.extraBytes }
        return extra > 0 ? "Rilsovi zauzimaju \(all.size). Višak je \(extra.size)." : "Rilsovi zauzimaju \(all.size). Viška nema."
    }
    private func place(_ r: ReelStorage) -> String { (r.folder.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
    private var places: [String] { var seen: Set<String> = []; return model.reels.map(place).filter { seen.insert($0).inserted } }
}

private struct StorageRow: View {
    var reel: ReelStorage, delete: () -> Void
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(reel.folder.lastPathComponent).font(.headline).lineLimit(1)
                Text(note).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            amount("Ukupno", reel.total, .secondary)
            amount("Višak", reel.extraBytes, reel.extraBytes > 0 ? .primary : .secondary)
            Button("Obriši…", action: delete).help("Prvo vidiš šta se briše, pa potvrđuješ.")
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Prikaži u Finder-u") { NSWorkspace.shared.activateFileViewerSelecting([reel.folder]) }
            if let v = reel.video { Button("Prikaži poslednji video") { NSWorkspace.shared.activateFileViewerSelecting([v]) } }
        }
    }
    private var note: String {
        guard let v = reel.video, let d = reel.rendered else { return "Još nije izvezen" }
        return "\(v.lastPathComponent), \(d.formatted(.dateTime.day().month().year().locale(Locale(identifier: "sr_Latn_RS"))))"
    }
    private func amount(_ label: String, _ n: Int64, _ style: HierarchicalShapeStyle) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(n.size).monospacedDigit().foregroundStyle(style)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(width: 76, alignment: .trailing).accessibilityElement(children: .combine)
    }
}

/// The one question: what stays. The amount is on the button.
private struct CleanSheet: View {
    var reel: ReelStorage, clean: (ReelStorage.Mode, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode: ReelStorage.Mode
    @State private var keep = true
    init(reel: ReelStorage, clean: @escaping (ReelStorage.Mode, Bool) -> Void) { self.reel = reel; self.clean = clean; _mode = State(initialValue: !reel.extra.isEmpty ? .extra : !reel.working.isEmpty ? .videoOnly : .all) }
    private var name: String { reel.folder.lastPathComponent }
    private var keeps: Bool { keep && !reel.originals.isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Heading(mode == .all ? "Obriši ceo rils „\(name)“?" : reel.video == nil ? "Rils „\(name)“ nije izvezen" : "Zadovoljan rilsom „\(name)“?", note)
            VStack(spacing: 8) {
                if !reel.extra.isEmpty { choice(.extra, "Obriši samo višak", reel.extraBytes, "Ostaje i sve što poslednja verzija koristi, pa rils i dalje možeš da menjaš.") }
                if !reel.working.isEmpty { choice(.videoOnly, "Ostavi samo video", reel.extraBytes + reel.workingBytes, "Za kasniju izmenu rils mora ponovo da se složi iz originalnih snimaka.") }
                choice(.all, "Obriši sve", reel.allBytes(keepOriginals: keeps), keeps ? "Briše ceo rils: video, projekat i sve što je program napravio." : "Briše ceo rils: video, projekat, kadrove, glas, muziku i tekstove.")
            }
            if mode == .all, !reel.originals.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Zadrži fajlove koje si sam ubacio (\(reel.originalBytes.size))", isOn: $keep)
                    Text("Možda su to jedini primerci. Ostaju u folderu rilsa.").font(.callout).foregroundStyle(.secondary).padding(.leading, 20)
                }
            }
            VStack(spacing: 6) { ForEach(lines, id: \.0) { l in HStack { Text(l.0); Spacer(); Text(l.1.size).monospacedDigit() } } }.font(.callout).foregroundStyle(.secondary)
            Text("Fajlovi idu u Trash i odatle mogu da se vrate. Prostor se oslobodi kad isprazniš Trash.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Kasnije", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .all ? "Obriši sve, \(bytes.size)" : "Obriši \(bytes.size)") { dismiss(); clean(mode, keeps) }.buttonStyle(.borderedProminent).tint(Color.bad)
            }.controlSize(.large)
        }.padding(24).frame(width: 480).background(LetsAppQuit())
    }
    private var note: String {
        if mode == .all { return "Od rilsa ne ostaje ništa\(keeps ? " osim fajlova koje si sam ubacio" : ""). Snimci van foldera rilsa se ne diraju." }
        return "Obriši ono što više ne treba. Ostaju \(reel.video?.lastPathComponent ?? "video"), originalni snimci, glas, muzika i tekstovi."
    }
    private var bytes: Int64 { mode == .all ? reel.allBytes(keepOriginals: keeps) : reel.items(mode).reduce(0) { $0 + $1.bytes } }
    /// What the amount is made of.
    private var lines: [(String, Int64)] {
        let items = reel.items(mode)
        var out = ReelStorage.Kind.allCases.map { k in (k.rawValue, items.filter { $0.kind == k }.reduce(Int64(0)) { $0 + $1.bytes }) }
        if mode == .all {
            out.append(("Poslednji video", reel.videoBytes)); out.append(("Kopija u folderu Gotovi videi", reel.finishedBytes))
            out.append(("Projekti i ostali fajlovi", bytes - out.reduce(0) { $0 + $1.1 }))
        }
        return out.filter { $0.1 > 0 }
    }
    private func choice(_ m: ReelStorage.Mode, _ title: String, _ bytes: Int64, _ text: String) -> some View {
        Button { mode = m } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: mode == m ? "largecircle.fill.circle" : "circle").foregroundStyle(mode == m ? Color.accentColor : .secondary).font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(title).font(.headline); Spacer(); Text(bytes.size).monospacedDigit().foregroundStyle(.secondary) }
                    Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(mode == m ? 0.6 : 0.25), in: .rect(cornerRadius: 10))
            .overlay { if mode == m { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
        }.buttonStyle(Press()).accessibilityAddTraits(mode == m ? .isSelected : [])
    }
}

/// An unanswered question must not keep the program open when the skill or the user quits it.
private struct LetsAppQuit: NSViewRepresentable {
    final class Probe: NSView { override func viewDidMoveToWindow() { window?.preventsApplicationTerminationWhenModal = false } }
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ v: NSView, context: Context) {}
}

struct StorageButton: View {
    @Environment(\.openWindow) private var open
    var body: some View { Button("Prostor koji zauzimaju rilsovi…") { open(id: "storage") } }
}

extension Int64 { var size: String { formatted(.byteCount(style: .file).locale(Locale(identifier: "sr_Latn_RS"))) } }
