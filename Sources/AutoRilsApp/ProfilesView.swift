import SwiftUI
import AutoRilsCore

struct ProfilesView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var updater: Updater
    @State private var pick: UUID?
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Profil", selection: $pick) { ForEach(store.profiles) { Text($0.name).tag(Optional($0.id)) } }.frame(width: 260)
                Spacer()
                Button("Novi profil") { let p = Profile(name: unique("Novi profil"), settings: ReelSettings()); store.profiles.append(p); pick = p.id }
                Button("Obriši") { store.profiles.removeAll { $0.id == pick }; pick = store.profiles.first?.id }.disabled(store.profiles.count < 2)
            }.padding([.horizontal, .top], 20)
            if let i = store.profiles.firstIndex(where: { $0.id == pick }) {
                let s = $store.profiles[i].settings
                Form {
                    TextField("Ime", text: $store.profiles[i].name)
                    Picker("Jezik govora", selection: s.language) { Text("Srpski").tag("sr"); Text("Engleski").tag("en") }
                    Section("Titl i naslov") {
                        Picker("Izgled titla", selection: s.captionStyle) { ForEach(CaptionStyle.allCases) { Text($0.label).tag($0) } }
                        Toggle("Istakni reč koja se izgovara", isOn: s.highlightWord)
                        TextLook(settings: s)
                    }
                    Section("Kraj rilsa") {
                        Toggle("Završni kadar sa pozivom", isOn: s.endCard)
                        TextField("Tekst poziva", text: s.endText).disabled(!store.profiles[i].settings.endCard)
                    }
                    Section("Imena koja moraju biti tačno napisana") {
                        NamesField(names: s.glossary).id(pick)
                    }
                    Section("Program") {
                        Toggle("Proveri novu verziju pri pokretanju", isOn: updater.$automatic).help("Program tada pita GitHub za broj najnovije verzije. Ništa drugo se ne šalje.")
                    }
                }.formStyle(.grouped)
            }
        }
        .frame(width: 540, height: 640)
        .onAppear { pick = pick ?? store.profiles.first?.id }
    }
    func unique(_ n: String) -> String { var k = 1, r = n; while store.profiles.contains(where: { $0.name == r }) { k += 1; r = "\(n) \(k)" }; return r }
}

/// Font and colours, the same controls for a profile and for one reel.
struct TextLook: View {
    @Binding var settings: ReelSettings
    static let fonts = ["Helvetica Neue", "Avenir Next", "Arial", "Verdana", "Georgia", "Trebuchet MS"]
    var body: some View {
        Picker("Font", selection: $settings.font) { ForEach(Self.fonts, id: \.self) { Text($0).tag($0) } }
        ColorPicker("Boja teksta", selection: color($settings.textHex), supportsOpacity: false)
        ColorPicker("Boja detalja", selection: color($settings.accentHex), supportsOpacity: false).help("Istaknuta reč i crta ispod teksta na naslovnoj slici i završnom kadru")
    }
    func color(_ h: Binding<String>) -> Binding<Color> {
        .init(get: {
            let v = Int(h.wrappedValue.dropFirst(), radix: 16) ?? 0xffffff
            return Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
        }, set: { c in
            guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
            h.wrappedValue = String(format: "#%02x%02x%02x", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
        })
    }
}

/// Keeps the raw text while typing, so a comma does not vanish under the cursor.
struct NamesField: View {
    @Binding var names: [String]
    @State private var text = ""
    var body: some View {
        TextField("Imena", text: $text, prompt: Text("Đakovica, Skadarlija")).labelsHidden()
            .onAppear { text = names.joined(separator: ", ") }
            .onChange(of: text) { names = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    }
}
