import SwiftUI
import AutoRilsCore

/// Light, dark or whatever the Mac uses. Set on the whole app, so sheets, menus and alerts follow too.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "appearance"
    var id: String { rawValue }
    var label: String { switch self { case .system: "Kao sistem"; case .light: "Svetla"; case .dark: "Tamna" } }
    @MainActor func apply() {
        NSApplication.shared.appearance = switch self { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
    }
}

struct AppearancePicker: View {
    @AppStorage(Appearance.key) private var choice = Appearance.system
    var body: some View {
        Picker("Izgled programa", selection: $choice) { ForEach(Appearance.allCases) { Text($0.label).tag($0) } }
    }
}

/// System green, orange and red are too pale for text on white, so the light look gets darker ones.
extension Color {
    static let good = pair(0x1f7a35, .systemGreen), warn = pair(0xa84f00, .systemOrange), bad = pair(0xc02020, .systemRed)
    private static func pair(_ light: Int, _ dark: NSColor) -> Color {
        let l = NSColor(srgbRed: CGFloat(light >> 16 & 255) / 255, green: CGFloat(light >> 8 & 255) / 255, blue: CGFloat(light & 255) / 255, alpha: 1)
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : l })
    }
}

/// What belongs to the whole app; profiles have their own tab.
struct ProgramSettings: View {
    @EnvironmentObject var updater: Updater
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            AppearancePicker().pickerStyle(.segmented)
            Toggle("Proveri novu verziju pri pokretanju", isOn: updater.$automatic).help("Program tada pita GitHub za broj najnovije verzije. Ništa drugo se ne šalje.")
            Section("Prepoznavanje govora") {
                if store.hasLarge {
                    Toggle("Koristi veliki model", isOn: store.$useLarge).help("Tačniji je na srpskom, a radi oko tri puta sporije. Isključeno: rade mali modeli iz programa.")
                    LabeledContent("Zauzima 574 MB") { Button("Obriši") { store.deleteLarge() }.help("Oslobađa mesto na disku. Rade mali modeli iz programa.") }
                } else {
                    LabeledContent("Veliki model, tačniji za srpski") { LargeModelButton() }
                }
            }
        }.formStyle(.grouped).frame(width: 540, height: 260)
    }
}
