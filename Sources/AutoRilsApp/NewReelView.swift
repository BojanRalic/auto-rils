import SwiftUI
import AutoRilsCore

/// Name and place are all it takes; the app makes the folder and everything inside it.
struct NewReelSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var problem: String?
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Heading("Novi rils", "Program pravi folder sa podfolderima: \(MediaRole.allCases.map(\.rawValue).joined(separator: ", ")).")
            VStack(alignment: .leading, spacing: 6) {
                Text("Ime").font(.headline)
                TextField("Ime rilsa", text: $name, prompt: Text("Jutro na moru")).labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large).focused($typing).onSubmit(create)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Gde").font(.headline)
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text((store.home.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).help(store.home.path)
                    Spacer()
                    Button("Promeni…") { store.pickHome(); problem = nil }
                }
                Text("Program pamti ovo mesto za sledeći put.").font(.callout).foregroundStyle(.secondary)
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.bad).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Otkaži", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Napravi foldere", action: create).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(MediaScanner.folderName(name).isEmpty)
            }.controlSize(.large)
        }
        .padding(24).frame(width: 460)
        .onAppear { typing = true }
        .onChange(of: name) { _ in problem = nil }
    }
    func create() {
        do { try store.create(name); dismiss() } catch { problem = error.localizedDescription }
    }
}

/// Shown until the first file arrives: what goes where, one click away from the right folder.
struct EmptyFolders: View {
    @ObservedObject var reel: Reel
    var body: some View {
        VStack(spacing: 0) {
            ForEach([MediaRole.kamera, .glas, .kadrovi, .muzika, .logo], id: \.self) { r in
                Button { open(r) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: r.icon).font(.title3).foregroundStyle(Color.accentColor).frame(width: 28).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) { Text(r.rawValue).font(.headline); Text(r.hint).foregroundStyle(.secondary) }
                        Spacer()
                        Text("Otvori").foregroundStyle(.secondary)
                    }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(.rect)
                }.buttonStyle(Press()).help("Otvori folder „\(r.rawValue)“ u Finder-u")
                if r != .logo { Divider().padding(.leading, 56) }
            }
        }
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
    }
    func open(_ r: MediaRole) {
        do { try MediaScanner.createSubfolders(in: reel.project.folder); NSWorkspace.shared.open(reel.project.folder.appendingPathComponent(r.rawValue)) } catch { reel.phase = .failed("Ne mogu da otvorim folder. Proveri da li je disk priključen.") }
    }
}
