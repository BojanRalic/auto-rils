import SwiftUI
import AutoRilsCore

/// Checks GitHub for a new version when asked, and at launch only if the user switched that on.
@MainActor final class Updater: ObservableObject {
    @Published var available: Release?
    @Published var status: String?          // while checking or downloading
    @Published var message: String?         // outcome, shown in an alert
    @Published var offer = false
    @AppStorage("checkUpdates") var automatic = false
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    func check(quiet: Bool = false) {
        guard status == nil else { return }
        status = "Proveravam…"
        Task {
            defer { status = nil }
            do {
                let r = try await Release.latest()
                if Release.isNewer(r.version, than: Self.version) { available = r; offer = !quiet }
                else if !quiet { message = "Imaš najnoviju verziju: \(Self.version)." }
            } catch { if !quiet { message = error.localizedDescription } }
        }
    }

    /// The bundled installer downloads and verifies while the app is open, then waits for it to quit and swaps the files.
    func install(whenDone save: @escaping () -> Void) {
        guard status == nil, let script = Bundle.main.url(forResource: "install", withExtension: "sh") else { return }
        status = "Preuzimam novu verziju…"
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script.path, "--dest", Bundle.main.bundleURL.deletingLastPathComponent().path, "--wait", "\(ProcessInfo.processInfo.processIdentifier)"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { status = nil; message = "Ažuriranje nije pokrenuto."; return }
        Task {
            var problem = "Ažuriranje nije uspelo. Pokušaj ponovo."
            do {
                for try await line in out.fileHandleForReading.bytes.lines {
                    if line == "SPREMNO" { save(); NSApp.terminate(nil); return }
                    if line.hasPrefix("GREŠKA: ") { problem = String(line.dropFirst(8)) }
                }
            } catch {}
            status = nil; message = problem
        }
    }
}

struct VersionFooter: View {
    @EnvironmentObject var updater: Updater
    var body: some View {
        HStack {
            if let s = updater.status { ProgressView().controlSize(.mini); Text(s) }
            else if let r = updater.available { Button("Ažuriraj na \(r.version)") { updater.offer = true }.buttonStyle(.link) }
            else { Text("Verzija \(Updater.version)"); Spacer(); Button("Proveri novu") { updater.check() }.buttonStyle(.link).help("Pita GitHub da li postoji novija verzija. Ništa drugo se ne šalje.") }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
