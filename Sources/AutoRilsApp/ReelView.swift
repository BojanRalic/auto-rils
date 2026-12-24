import SwiftUI
import AVFoundation
import AutoRilsCore

struct ReelView: View {
    @ObservedObject var reel: Reel
    @EnvironmentObject var store: Store
    var body: some View {
        ScrollViewReader { page in ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Setup()
                if let r = reel.result { ResultSection(reel: reel, result: r).id("result") }
                MaterialSection(reel: reel)
                if !reel.speech.isEmpty { SpeechSection(reel: reel) }
                if !reel.assets.isEmpty { ChoicesSection(reel: reel) }
            }
            .padding(24).frame(maxWidth: 752).frame(maxWidth: .infinity) // a grouped form never gets wider than 704
        }.onChange(of: reel.results.map(\.id)) { _ in
            Task { // the section has to be on the page before the page can scroll to it
                try? await Task.sleep(for: .milliseconds(120))
                withAnimation(.spring(response: 0.4, dampingFraction: 1)) { page.scrollTo("result", anchor: .top) }
            }
        } }
        .safeAreaInset(edge: .bottom, spacing: 0) { ActionBar(reel: reel) }
        .task { try? await Task.sleep(for: .milliseconds(50)); NSApp.keyWindow?.makeFirstResponder(nil) } // no field is selected until the user picks one
        .navigationTitle(reel.name)
        .toolbar {
            ToolbarItem {
                Picker("Profil", selection: .init(get: { reel.project.profile }, set: { n in if let p = store.profiles.first(where: { $0.name == n }) { store.apply(p, to: reel) } })) {
                    ForEach(store.profiles) { Text($0.name).tag($0.name) }
                    // A folder from another Mac may use a profile that does not exist here; its settings still apply.
                    if !store.profiles.contains(where: { $0.name == reel.project.profile }) { Text(reel.project.profile).tag(reel.project.profile) }
                }.help("Profil određuje jezik, izgled titla, boje i ritam")
            }
        }
    }
}

/// Shown only while something is missing on this Mac.
struct Setup: View {
    var body: some View {
        if FilmCraftApp.url == nil {
            Notice(icon: "exclamationmark.triangle", text: "FilmCraft nije instaliran. Projekat može da se napravi, a za pregled i izvoz je potreban FilmCraft.") {
                Link("Preuzmi FilmCraft", destination: URL(string: "https://github.com/storytold/filmcraft/releases/latest")!)
            }
        }
    }
}

/// The optional large model: one click, then progress. Shown in the settings and under a Serbian text.
struct LargeModelButton: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if let d = store.download { ProgressView(value: d).frame(width: 140).accessibilityLabel("Preuzimam veliki model") } else { Button("Preuzmi (574 MB)") { store.downloadLarge() } }
    }
}

struct Notice<A: View>: View {
    var icon: String, text: String
    @ViewBuilder var action: A
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
            action
        }.padding(14).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12))
    }
}

struct Heading: View {
    var title: String, note: String?
    init(_ t: String, _ n: String? = nil) { title = t; note = n }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.weight(.semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            if let note { Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

// MARK: Material

struct MaterialSection: View {
    @ObservedObject var reel: Reel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Heading("Materijal", note)
                Spacer()
                Button { reel.scan() } label: { Label("Osveži", systemImage: "arrow.clockwise") }.disabled(reel.phase.busy)
            }
            if case .scanning(let p) = reel.phase { ProgressView(value: p) { Text("Pregledam snimke i slike").font(.callout).foregroundStyle(.secondary) } }
            else if reel.assets.isEmpty {
                EmptyFolders(reel: reel)
            }
            ForEach(MediaRole.allCases, id: \.self) { role in
                let list = reel.assets.filter { $0.role == role }
                if !list.isEmpty {
                    Text(role.label).font(.headline).padding(.top, 4)
                    if role == .glas || role == .muzika { ForEach(list) { SoundRow(asset: $0, reel: reel) } }
                    else { LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], spacing: 14) { ForEach(list) { Tile(asset: $0, reel: reel) } } }
                }
            }
        }
    }
    var note: String {
        if reel.assets.isEmpty { return "Ubaci fajlove u foldere. Program ih sam primeti i prikaže ovde." }
        let off = reel.assets.filter { $0.problem != nil && !reel.project.isOn($0) }.count
        return off == 0 ? "Klikni na snimak da ga isključiš ili uključiš." : "Klikni na snimak da ga isključiš ili uključiš. Program je sam isključio: \(off)."
    }
}

extension Reel {
    func toggle(_ a: MediaAsset) {
        if project.isOn(a) { project.disabled.insert(a.id); project.enabledAnyway.remove(a.id) }
        else { project.disabled.remove(a.id); if a.problem != nil { project.enabledAnyway.insert(a.id) } }
    }
}

struct SoundRow: View {
    var asset: MediaAsset
    @ObservedObject var reel: Reel
    var body: some View {
        Toggle(isOn: .init(get: { reel.project.isOn(asset) }, set: { _ in reel.toggle(asset) })) {
            HStack { Text(asset.url.lastPathComponent); Text(ReelBuilder.clock(asset.duration)).foregroundStyle(.secondary).monospacedDigit() }
        }
    }
}

struct Tile: View {
    var asset: MediaAsset
    @ObservedObject var reel: Reel
    @State private var image: CGImage?
    var body: some View {
        let on = reel.project.isOn(asset)
        Button { reel.toggle(asset) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Color.secondary.opacity(0.12)
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .overlay { if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() } }
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                            .symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.accentColor : .black.opacity(0.35)).shadow(radius: 2).padding(6)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if asset.kind == .video { Text(ReelBuilder.clock(asset.duration)).font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.55), in: .capsule).padding(6) }
                    }
                    .saturation(on ? 1 : 0).opacity(on ? 1 : 0.45)
                Text(asset.name).font(.caption).lineLimit(1)
                if let p = asset.problem { Text(p).font(.caption2).foregroundStyle(Color.warn).lineLimit(1) }
                else if let r = reel.usedIn[asset.id] { Text("Korišćen: \(r)").font(.caption2).foregroundStyle(.secondary).lineLimit(1).help("Ovaj snimak je već u rilsu „\(r)“") }
                else if reel.project.noWhiteBalance.contains(asset.id) { Text("Bez balansa belog").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .buttonStyle(Press())
        .help(asset.problem ?? asset.url.lastPathComponent)
        .accessibilityLabel(asset.name).accessibilityValue(on ? "Uključen" : "Isključen")
        .contextMenu {
            Button(reel.project.noWhiteBalance.contains(asset.id) ? "Uključi balans belog" : "Bez balansa belog") {
                if reel.project.noWhiteBalance.remove(asset.id) == nil { reel.project.noWhiteBalance.insert(asset.id) }
            }
            Button("Prikaži u Finder-u") { NSWorkspace.shared.activateFileViewerSelecting([asset.url]) }
        }
        .task(id: asset.id) { image = await Thumbnails.shared.get(asset) }
    }
}

struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var still
    func makeBody(configuration c: Configuration) -> some View {
        c.label.contentShape(.rect).scaleEffect(c.isPressed && !still ? 0.97 : 1).opacity(c.isPressed ? 0.85 : 1).animation(.spring(response: 0.3, dampingFraction: 1), value: c.isPressed)
    }
}

actor Thumbnails {
    static let shared = Thumbnails()
    private var cache: [String: CGImage] = [:]
    func get(_ a: MediaAsset, at time: Double? = nil) async -> CGImage? {
        let key = a.id + (time.map { "@\($0)" } ?? "")
        if let c = cache[key] { return c }
        var img: CGImage?
        if a.kind == .photo, let s = CGImageSourceCreateWithURL(a.url as CFURL, nil) {
            img = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 360] as CFDictionary)
        } else {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: a.url)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 360, height: 360)
            img = try? await g.image(at: CMTime(seconds: time ?? a.duration / 2, preferredTimescale: 600)).image
        }
        cache[key] = img
        return img
    }
}

// MARK: Speech

struct SpeechSection: View {
    @ObservedObject var reel: Reel
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Heading("Tekst", reel.needsTranscript ? "Program prvo sluša snimak i zapisuje tekst." : "Pročitaj i ispravi tekst. Tako će pisati u titlu.")
                Spacer()
                Picker("Jezik", selection: $reel.project.settings.language) { Text("Srpski").tag("sr"); Text("Engleski").tag("en") }.fixedSize()
                if !reel.needsTranscript { Button("Prepoznaj ponovo") { reel.transcribe() }.disabled(reel.phase.busy).help("Zamenjuje tekst i tvoje ispravke") }
            }
            if reel.needsTranscript {
                Button { reel.transcribe() } label: { Label("Prepoznaj govor", systemImage: "waveform") }.controlSize(.large).disabled(reel.phase.busy)
            } else {
                let s = reel.sentences
                let words = reel.project.words ?? [], hints = words.filter { $0.isSuggested && !$0.cut }.count
                if words.contains(where: { $0.hint == SpeechEditor.attempt && $0.cut }) {
                    Notice(icon: "arrow.uturn.backward", text: "Kad je rečenica ponovljena zbog greške, ostaje poslednji pokušaj. Raniji su precrtani i ne ulaze u rils. „Vrati“ ih vraća.") {}
                }
                if words.contains(where: { $0.hint == SpeechEditor.maybeAttempt && !$0.cut }) {
                    Notice(icon: "questionmark.circle", text: "Dva susedna dela teksta su veoma slična. Ako je prvi pogrešan pokušaj, klikni „Iseci“ pored njega.") {}
                }
                let silent = words.filter { $0.isUnwritten && !$0.cut }.map { ReelBuilder.clock($0.start) }
                if !silent.isEmpty {
                    Notice(icon: "ear", text: "Čuje se govor kog nema u tekstu: \(silent.prefix(5).joined(separator: ", "))\(silent.count > 5 ? "…" : ""). U tom redu klikni „Iseci“ ili upiši šta je rečeno.") {}
                }
                if hints > 0 {
                    Notice(icon: "scissors", text: "Našao sam poštapalice i ponavljanja: \(hints). Klikni na narandžastu reč da je isečeš iz slike i zvuka.") { Button("Iseci sve") { reel.cutHints() } }
                }
                VStack(spacing: 0) { ForEach(s, id: \.first!.id) { SentenceRow(words: $0, reel: reel); if $0.first!.id != s.last?.first?.id { Divider() } } }
                    .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
                if !store.hasLarge, reel.project.settings.language == "sr" {
                    HStack { Text("Ima mnogo grešaka? Veliki model je tačniji za srpski. Preuzima se jednom, pa klikni „Prepoznaj ponovo“.").font(.callout).foregroundStyle(.secondary); Spacer(); LargeModelButton() }
                }
            }
        }
    }
}

extension Reel {
    var sentences: [[Word]] {
        var out: [[Word]] = [], cur: [Word] = []
        let all = project.words ?? []
        for (i, w) in all.enumerated() {
            if let l = cur.last, l.file != w.file || l.take != w.take || w.isUnwritten { out.append(cur); cur = [] }
            cur.append(w)
            if w.text.closes(before: i + 1 < all.count ? all[i + 1].text : nil) || cur.count >= 24 { out.append(cur); cur = [] }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
    func replace(_ old: [Word], with new: [Word]) {
        guard var all = project.words, let a = all.firstIndex(where: { $0.id == old.first?.id }), a + old.count <= all.count else { return }
        all.replaceSubrange(a..<(a + old.count), with: new); project.words = all
    }
    func cutHints() { project.words = project.words?.map { var w = $0; if w.isSuggested { w.cut = true }; return w } }
}

extension Word {
    /// Set when the word belongs to an earlier attempt of a sentence, or stands for voice without text. Such words get a row of their own.
    var take: String? { hint == SpeechEditor.attempt || hint == SpeechEditor.maybeAttempt || isUnwritten ? hint : nil }
    /// Voice that the model heard but did not write down.
    var isUnwritten: Bool { hint == SpeechEditor.unwritten }
    /// A filler word or a doubled one, which the user cuts by clicking it.
    var isSuggested: Bool { hint != nil && take == nil }
}

struct SentenceRow: View {
    var words: [Word]
    @ObservedObject var reel: Reel
    @State private var draft = ""
    @State private var showWords = false
    @FocusState private var editing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(ReelBuilder.clock(words[0].start)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if take != nil, allCut {
                    Text(shownText).strikethrough().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("Isečeno: \(shownText)")
                } else {
                    TextField("Rečenica", text: $draft, prompt: Text("Govor bez teksta. Upiši šta je rečeno."), axis: .vertical).textFieldStyle(.plain).font(.body).focused($editing).onSubmit(commit)
                        .strikethrough(allCut).labelsHidden()
                }
                if let take { Button(allCut ? "Vrati" : "Iseci") { set(Set(words.map(\.id)), !allCut) }.controlSize(.small).help(allCut ? "Vrati \(take) u rils" : "Iseci \(take)") }
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 1)) { showWords.toggle() } } label: { Image(systemName: "scissors") }
                    .buttonStyle(.borderless).help("Iseci pojedine reči ili celu rečenicu").accessibilityLabel("Iseci reči").disabled(words[0].isUnwritten)
            }
            // A whole attempt has its own button; its words show up one by one only when some of them are cut.
            let shown = words.filter { showWords || $0.isSuggested || ($0.cut && !(take != nil && allCut)) }
            if !shown.isEmpty {
                Flow {
                    ForEach(shown) { w in
                        Button { set([w.id], !w.cut) } label: { Text(w.text).strikethrough(w.cut) }
                            .buttonStyle(.bordered).controlSize(.small).tint(w.cut ? .bad : w.isSuggested ? .warn : nil)
                            .help(w.cut ? "Vrati reč" : w.hint.map { "Iseci: \($0)" } ?? "Iseci reč")
                    }
                    if showWords, take == nil { Button(allCut ? "Vrati celu rečenicu" : "Iseci celu rečenicu") { set(Set(words.map(\.id)), !allCut) }.controlSize(.small) }
                }
            }
        }
        .padding(12)
        .onAppear { draft = joined }
        .onChange(of: joined) { draft = $0 } // on macOS 13 this closure still sees the old words
        .onChange(of: editing) { if !$0 { commit() } }
    }
    var take: String? { words[0].take }
    var allCut: Bool { words.allSatisfy(\.cut) }
    var shownText: String { words[0].isUnwritten ? "Govor bez teksta" : joined }
    var joined: String { words.map(\.text).joined(separator: " ") }
    func commit() { guard draft != joined else { return }; let n = SpeechEditor.retime(words, text: draft); if n == words { draft = joined } else { reel.replace(words, with: n) } }
    func set(_ ids: Set<UUID>, _ cut: Bool) { reel.replace(words, with: words.map { var w = $0; if ids.contains(w.id) { w.cut = cut }; return w }) }
}

struct Flow: Layout {
    var gap: CGFloat = 6
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { run(p.width ?? 600, subviews).1 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, o) in zip(subviews, run(b.width, subviews).0) { v.place(at: CGPoint(x: b.minX + o.x, y: b.minY + o.y), proposal: .unspecified) }
    }
    private func run(_ width: CGFloat, _ s: Subviews) -> ([CGPoint], CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, out: [CGPoint] = []
        for v in s { let z = v.sizeThatFits(.unspecified); if x > 0, x + z.width > width { x = 0; y += row + gap; row = 0 }; out.append(CGPoint(x: x, y: y)); x += z.width + gap; row = max(row, z.height) }
        return (out, CGSize(width: width, height: y + row))
    }
}

// MARK: Choices

struct ChoicesSection: View {
    @ObservedObject var reel: Reel
    @EnvironmentObject var store: Store
    @State private var more = false
    var body: some View {
        let s = $reel.project.settings
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Heading("Izgled i ritam")
                Spacer()
                Menu("Šablon") { ForEach(Template.allCases) { t in Button { t.apply(to: &reel.project.settings) } label: { Text(t.label); Text(t.hint) } } }
                    .fixedSize().help("Podešava ritam, umetke, zvuk i kraj za određenu vrstu rilsa. Jezik, boje i font ostaju.")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Koliko često se menja kadar?").font(.headline)
                Picker("Ritam", selection: s.tempo) { ForEach(Tempo.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                Text(reel.talking ? "Dok se priča u kameru, ritam određuje koliko često se pojavi umetak." : reel.project.settings.tempo.hint).font(.callout).foregroundStyle(.secondary)
            }
            Form {
                Section {
                    if reel.speech.isEmpty {
                        Picker("Dužina rilsa", selection: s.lengthWithoutVoice) { ForEach([15.0, 30, 45, 60, 90, 120, 180], id: \.self) { Text("\(Int($0)) s").tag($0) } }
                    }
                    if reel.talking { Picker("Umeci dok se priča", selection: s.insertStyle) { ForEach(InsertStyle.allCases) { Text($0.label).tag($0) } } }
                    Toggle("Automatski balans belog", isOn: s.whiteBalance)
                    Toggle("Ujednači osvetljenje kadrova", isOn: s.matchExposure)
                }
                if reel.hasMusic {
                    Section("Pesma") {
                        Picker("Gde se dodaje pesma", selection: s.musicInInstagram) { Text("U videu").tag(false); Text("Dodajem je u Instagramu").tag(true) }
                        if reel.project.settings.musicInInstagram { Text("Rezovi prate pesmu, a u videu je utišana. Posle pravljenja piše od koje sekunde da je pustiš u Instagramu.").font(.callout).foregroundStyle(.secondary) }
                        else if !reel.speech.isEmpty { Picker("Muzika ispod glasa", selection: s.musicLevel) { ForEach(MusicLevel.allCases) { Text($0.label).tag($0) } } }
                    }
                }
                Section("Tekst na ekranu") {
                    if !reel.speech.isEmpty {
                        Toggle("Titl", isOn: s.captions)
                        if reel.project.settings.captions {
                            Picker("Izgled titla", selection: s.captionStyle) { ForEach(CaptionStyle.allCases) { Text($0.label).tag($0) } }
                            Toggle("Istakni reč koja se izgovara", isOn: s.highlightWord)
                        }
                    }
                    TextLook(settings: s)
                    TextField("Naslov na početku", text: s.headline, prompt: Text("Prazno = bez naslova"))
                    TextField("Tekst na naslovnoj slici", text: s.coverText, prompt: Text("Prazno = samo slika"))
                    Toggle("Završni kadar sa pozivom", isOn: s.endCard)
                    if reel.project.settings.endCard { TextField("Tekst poziva", text: s.endText) }
                }
                if more {
                    Section("Ritam") {
                        Slide("Najkraći kadar", s.minShot, 0.3...2, 0.1, "s"); Slide("Najduži kadar", s.maxShot, 2...12, 0.5, "s")
                        Toggle("Brži početak, prve 3 sekunde", isOn: s.fastStart)
                        LabeledContent("Odstupanje od pravilnog ritma") { Slider(value: s.variation, in: 0...0.8).frame(width: 180).accessibilityLabel("Odstupanje od ritma") }
                    }
                    Section("Zvuk") {
                        if !reel.speech.isEmpty { Slide("Najduža pauza u govoru", s.pauseSeconds, 0.2...2, 0.1, "s") }
                        if reel.hasMusic {
                            Toggle("Program bira najjači deo pesme", isOn: .init(get: { reel.project.settings.musicStart == nil }, set: { reel.project.settings.musicStart = $0 ? nil : 0 }))
                            if let v = reel.project.settings.musicStart { Slide("Pesma počinje od", .init(get: { v }, set: { reel.project.settings.musicStart = $0 }), 0...max(1, (reel.assets.first { $0.role == .muzika && reel.project.isOn($0) }?.duration ?? 60) - 5), 0.5, "s") }
                        }
                        Toggle("Tiho zadrži originalni zvuk snimaka", isOn: s.clipSound)
                        Toggle("Tihi zvučni efekti na prelazima", isOn: s.sfx)
                    }
                    Section("Kadar") {
                        Toggle("Iseci položene snimke na ceo ekran", isOn: s.cropLandscape)
                        Toggle("Blago pomeranje fotografija", isOn: s.photoMotion)
                        Toggle("Prikaži logo", isOn: s.showLogo)
                        if reel.talking { Toggle("Blago uvećanje na spojevima u govoru", isOn: s.punchIn).help("Skriva skok u slici tamo gde je pauza ili reč isečena") }
                        else {
                            Toggle("Kadrovi redom kojim su snimljeni", isOn: s.chronological)
                            Toggle("Podela na „Pre“ i „Posle“", isOn: s.beforeAfter).help("Snimke stavi u podfoldere pre i posle")
                        }
                        Toggle("Izbegavaj snimke iz prethodnih rilsova", isOn: s.avoidRecent)
                    }
                }
            }.formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).noContentMargins().fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, -20) // a grouped form adds its own margin; this lines it up with the rest
            HStack {
                Button(more ? "Manje podešavanja" : "Još podešavanja") { more.toggle() }
                Spacer()
                Button("Sačuvaj za profil „\(reel.project.profile)“") { store.saveAsDefault(reel) }.help("Novi rilsovi sa ovim profilom počinju od ovih podešavanja")
            }
        }
    }
}

struct Slide: View {
    var title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String
    init(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ s: Double, _ u: String) { title = t; value = v; range = r; step = s; unit = u }
    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: .init(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range).frame(width: 180).accessibilityLabel(title)
                Text("\(value.wrappedValue, format: .number.precision(.fractionLength(1)).locale(Locale(identifier: "sr_Latn"))) \(unit)").monospacedDigit().frame(width: 56, alignment: .trailing)
            }
        }
    }
}

// MARK: Action bar

struct ActionBar: View {
    @ObservedObject var reel: Reel
    var body: some View {
        HStack(spacing: 12) {
            switch reel.phase {
            case .working(let t, let p):
                ProgressView(value: p) { Text(t).font(.callout).lineLimit(1) }
                Button("Prekini") { reel.cancel() }
            case .failed(let t):
                Label(t, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.bad).textSelection(.enabled)
                Spacer()
            default:
                Text(hint).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
            }
            if !reel.phase.busy {
                if let r = reel.result {
                    Menu("Još") {
                        Button("Napravi tri verzije") { reel.make(three: true) }.disabled(!reel.canMake)
                        Button("Prikaži projekat u Finder-u") { NSWorkspace.shared.activateFileViewerSelecting([r.url]) }
                    }.fixedSize()
                    let open = Button("Otvori u FilmCraft-u") { FilmCraftApp.open(r.url) }
                    let again = Button("Napravi novu verziju") { reel.make() }.disabled(!reel.canMake)
                    // The filled button is the next sensible step: a new version after a change, FilmCraft otherwise.
                    if reel.changed { open; again.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command) }
                    else { again; open.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command) }
                } else {
                    Button("Napravi tri verzije") { reel.make(three: true) }.disabled(!reel.canMake).help("Isti materijal sa tri različita početka i ritma")
                    Button("Napravi rils") { reel.make() }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command).disabled(!reel.canMake)
                }
            }
        }
        .controlSize(.large).padding(.horizontal, 24).padding(.vertical, 14).background(.bar)
    }
    var hint: String {
        if case .scanning = reel.phase { return "Pregledam materijal. Kod dugih snimaka to traje minut ili dva." }
        if reel.needsTranscript { return "Prvo prepoznaj govor i pregledaj tekst." }
        if reel.footage.isEmpty && !reel.talking { return "Dodaj snimke ili slike u folder „kadrovi“." }
        if let r = reel.result { return reel.changed ? "Izmene ulaze u sledeću verziju." : "\(r.url.deletingPathExtension().lastPathComponent), \(Int(r.seconds.rounded())) s" }
        return "Posle pravljenja ovde gledaš rils, pa ga otvaraš u FilmCraft-u."
    }
}
