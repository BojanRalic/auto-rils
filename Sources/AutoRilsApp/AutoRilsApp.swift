import SwiftUI
import AutoRilsCore

@main struct AutoRilsApp: App {
    @StateObject private var store = Store()
    @StateObject private var updater = Updater()
    var body: some Scene {
        Window("Auto Rils", id: "main") {
            RootView().environmentObject(store).environmentObject(updater).frame(minWidth: 860, minHeight: 600)
        }
        .defaultSize(width: 1080, height: 800)
        .commands {
            CommandGroup(after: .appInfo) { Button("Proveri novu verziju…") { updater.check() } }
            CommandGroup(before: .toolbar) { AppearancePicker().pickerStyle(.menu); Divider() }
            CommandGroup(replacing: .help) { TutorialButton() }
            CommandGroup(replacing: .newItem) { Button("Novi rils…") { store.naming = true }.keyboardShortcut("n"); Button("Dodaj postojeći folder…") { store.pick() }.keyboardShortcut("o"); Divider(); StorageButton() }
        }
        Window("Kako se pravi rils", id: "tutorial") { TutorialView() }.defaultSize(width: 600, height: 760).defaultPosition(.trailing)
        Window("Prostor", id: "storage") { StorageView().environmentObject(store) }.defaultSize(width: 720, height: 520)
        Settings {
            TabView {
                ProgramSettings().tabItem { Label("Program", systemImage: "gearshape") }
                ProfilesView().tabItem { Label("Profili", systemImage: "person.2") }
            }.environmentObject(store).environmentObject(updater)
        }
    }
}

struct TutorialButton: View {
    @Environment(\.openWindow) private var open
    var body: some View { Button("Kako se pravi rils") { open(id: "tutorial") } }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var updater: Updater
    @Environment(\.openWindow) private var open
    @AppStorage("seenTutorial") private var seenTutorial = false
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    var body: some View {
        NavigationSplitView {
            List(selection: $store.selection) {
                Section("Rilsovi") { ForEach(store.reels) { ReelRow(reel: $0).tag($0.id) } }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    if store.reels.count > 1 {
                        Toggle("Ne čekaj da pregledam tekst", isOn: store.$skipReview).font(.callout).disabled(store.batching)
                            .help("Uključeno: program sam prepozna govor i napravi rils, zgodno preko noći. Isključeno: novi snimci čekaju da pročitaš tekst.")
                        Button { store.batching ? store.stopAll() : store.makeAll() } label: {
                            Label(store.batching ? "Prekini sve" : "Napravi sve", systemImage: store.batching ? "stop.fill" : "square.stack.3d.up").frame(maxWidth: .infinity)
                        }.controlSize(.large).help("Redom pravi sve rilsove koji nisu napravljeni ili su promenjeni. Mac ne ide na spavanje dok radi.")
                    }
                    VersionFooter()
                }.padding(12)
            }
        } detail: {
            if let r = store.current {
                ReelView(reel: r).id(r.id).task(id: r.id) { while !Task.isCancelled { try? await Task.sleep(for: .seconds(2)); await r.watch() } }
            } else { EmptyState() }
        }
        .sheet(isPresented: $store.naming) { NewReelSheet() }
        .onChange(of: appearance) { $0.apply() }
        .onAppear {
            appearance.apply()
            if !seenTutorial { seenTutorial = true; open(id: "tutorial") }
            if updater.automatic { updater.check(quiet: true) }
            if ProcessInfo.processInfo.environment["AUTO_RILS_PROSTOR"] != nil { open(id: "storage") }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in store.saveAll() }
        .alert("Izašla je verzija \(updater.available?.version ?? "")", isPresented: $updater.offer) {
            Button("Ažuriraj") {
                if store.batching || store.reels.contains(where: \.phase.busy) { updater.message = "Sačekaj da se rils završi, pa ažuriraj." } else { updater.install(whenDone: store.saveAll) }
            }
            Button("Kasnije", role: .cancel) {}
        } message: { Text("Program će se zatvoriti i sam ponovo otvoriti. Tvoji rilsovi i podešavanja ostaju.\n\n\(updater.available?.notes ?? "")") }
        .alert("Verzija programa", isPresented: .init(get: { updater.message != nil }, set: { if !$0 { updater.message = nil } })) { Button("U redu") {} } message: { Text(updater.message ?? "") }
        .toolbar { ToolbarItem { Button { open(id: "tutorial") } label: { Label("Kako se pravi rils", systemImage: "questionmark.circle") }.help("Kako se pravi rils, korak po korak") } }
        .toolbar { ToolbarItem { Button { open(id: "storage") } label: { Label("Prostor", systemImage: "internaldrive") }.help("Koliko prostora zauzima svaki rils i šta može da se obriše") } }
        .toolbar { ToolbarItem { Button { store.pick() } label: { Label("Dodaj postojeći folder", systemImage: "folder.badge.plus") }.help("Dodaj postojeći folder") } }
        .toolbar { ToolbarItem { Button { store.naming = true } label: { Label("Novi rils", systemImage: "plus") }.help("Novi rils: upiši ime, a program pravi foldere") } }
        .dropDestination(for: URL.self) { urls, _ in urls.forEach { store.add($0) }; return !urls.isEmpty }
        .alert("Auto Rils", isPresented: .init(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) { Button("U redu") {} } message: { Text(store.message ?? "") }
    }
}

struct EmptyState: View {
    @EnvironmentObject var store: Store
    var body: some View {
        EmptyNotice(title: "Napravi prvi rils", icon: "film.stack", text: "Upiši ime, a program pravi folder sa svim podfolderima. Ako već imaš folder sa snimcima, prevuci ga ovde.") {
            Button("Novi rils…") { store.naming = true }.controlSize(.large).buttonStyle(.borderedProminent)
            Button("Izaberi postojeći folder…") { store.pick() }.controlSize(.large)
            TutorialButton().buttonStyle(.link)
        }
    }
}

struct ReelRow: View {
    @ObservedObject var reel: Reel
    @EnvironmentObject var store: Store
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(reel.name).lineLimit(1)
                Text(status).font(.caption).foregroundStyle(failed ? AnyShapeStyle(Color.bad) : AnyShapeStyle(.secondary)).lineLimit(1)
            }
            Spacer()
            if reel.phase.busy { ProgressView().controlSize(.small) }
            else if reel.result != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.good).accessibilityLabel("Napravljen") }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Prikaži u Finder-u") { NSWorkspace.shared.activateFileViewerSelecting([reel.project.folder]) }
            Button("Ukloni sa liste") { store.remove(reel) }
        }
    }
    var failed: Bool { if case .failed = reel.phase { true } else { false } }
    var status: String {
        switch reel.phase {
        case .scanning: "Pregledam materijal"
        case .working(let t, _): t
        case .failed: "Greška"
        case .ready: reel.onlyVideo ? "Sačuvan je samo video" : reel.result != nil ? reel.changed ? "Ima novih izmena" : "Napravljen" : reel.assets.isEmpty ? "Nema materijala" : reel.needsTranscript ? "Čeka prepoznavanje govora" : "Spreman"
        }
    }
}
