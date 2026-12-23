import SwiftUI
import AVKit
import AutoRilsCore

/// What came out: preview, automatic check, shots that can be replaced, covers and the post text.
struct ResultSection: View {
    @ObservedObject var reel: Reel
    var result: Made
    @State private var player = AVPlayer()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Heading("Rils", "Ovo je mali brzi pregled. Pun kvalitet dobijaš izvozom iz FilmCraft-a.")
                Spacer()
                if reel.results.count > 1 {
                    Picker("Verzija", selection: $reel.chosen) { ForEach(reel.results.indices, id: \.self) { Text(reel.results[$0].letter).tag($0) } }
                        .pickerStyle(.segmented).fixedSize().help("A: po tvom izboru. B: brži ritam i drugi početak. C: treći početak.")
                }
            }
            HStack(alignment: .top, spacing: 20) {
                Group {
                    if result.preview != nil { Player(player: player) } else { Color.secondary.opacity(0.12).overlay { Button("Napravi brzi pregled") { reel.makePreview() }.disabled(reel.phase.busy) } }
                }
                .frame(width: 252, height: 448).clipShape(.rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 14) {
                    checks
                    if !result.covers.isEmpty { CoverRow(covers: result.covers) }
                    PostEditor(text: .init(get: { result.post }, set: { new in if let i = reel.results.firstIndex(where: { $0.id == result.id }) { reel.results[i].post = new } }))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !reel.pins.isEmpty { ShotStrip(reel: reel) { player.seek(to: CMTime(value: CMTimeValue($0.start), timescale: 30), toleranceBefore: .zero, toleranceAfter: .zero) } }
        }
        .onAppear { load(result.preview) }
        .onChange(of: result.preview) { load($0) }
        .onDisappear { player.pause() }
    }
    var checks: some View {
        VStack(alignment: .leading, spacing: 6) {
            if result.preview == nil && result.notes.isEmpty { Label("Slika i zvuk još nisu provereni", systemImage: "questionmark.circle").foregroundStyle(.secondary) }
            else if result.notes.isEmpty { Label("Kontrola slike i zvuka je u redu", systemImage: "checkmark.circle.fill").foregroundStyle(Color.good) }
            ForEach(result.notes, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warn) }
            ForEach(result.warnings, id: \.self) { Label($0, systemImage: "info.circle").foregroundStyle(.secondary) }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }
    func load(_ video: URL?) { player.pause(); player.replaceCurrentItem(with: video.map { AVPlayerItem(url: $0) }) }
}

struct Player: NSViewRepresentable {
    var player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView { let v = AVPlayerView(); v.player = player; v.controlsStyle = .inline; v.videoGravity = .resizeAspect; return v }
    func updateNSView(_ v: AVPlayerView, context: Context) { v.player = player }
}

struct CoverRow: View {
    var covers: [URL]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Naslovne slike").font(.headline)
            HStack(spacing: 10) {
                ForEach(covers, id: \.self) { u in
                    Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: {
                        Color.secondary.opacity(0.12).frame(width: 78, height: 139)
                            .overlay { if let i = Self.small(u) { Image(decorative: i, scale: 2).resizable().scaledToFill() } }
                            .clipShape(.rect(cornerRadius: 8))
                    }
                    .buttonStyle(Press()).draggable(u).help("Klik prikazuje sliku u Finder-u. Možeš i da je prevučeš.").accessibilityLabel("Naslovna slika \(u.deletingPathExtension().lastPathComponent)")
                }
            }
        }
    }
    static func small(_ u: URL) -> CGImage? {
        CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 280] as CFDictionary) }
    }
}

struct PostEditor: View {
    @Binding var text: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Opis objave").font(.headline)
                Spacer()
                Button(copied ? "Kopirano" : "Kopiraj") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                }.controlSize(.small)
            }
            TextEditor(text: $text).font(.body).scrollContentBackground(.hidden).padding(8).frame(height: 150)
                .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10)).accessibilityLabel("Opis objave")
        }
    }
}

struct ShotStrip: View {
    @ObservedObject var reel: Reel
    var show: (Pin) -> Void
    @State private var open: Int?
    var body: some View {
        let waiting = reel.pins.filter(reel.isReplaced).count
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(reel.talking ? "Umeci" : "Kadrovi").font(.headline)
                Text(waiting > 0 ? "Zamenjeno: \(waiting). Napravi novu verziju da ih vidiš." : "Klikni na kadar da ga zameniš. Ostali ostaju isti.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if !reel.project.pins.isEmpty { Button("Vrati automatski izbor") { reel.project.pins = [] }.controlSize(.small) }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(reel.pins) { p in
                        Button { show(p); open = p.id } label: { ShotTile(pin: p, reel: reel) }
                            .buttonStyle(Press())
                            .popover(isPresented: .init(get: { open == p.id }, set: { if !$0 { open = nil } }), arrowEdge: .bottom) { Swap(pin: p, reel: reel) { open = nil } }
                    }
                }.padding(.bottom, 10)
            }
        }
    }
}

struct ShotTile: View {
    var pin: Pin
    @ObservedObject var reel: Reel
    @State private var image: CGImage?
    var body: some View {
        let new = reel.isReplaced(pin), a = reel.assets.first { $0.id == pin.file }
        VStack(alignment: .leading, spacing: 4) {
            Color.secondary.opacity(0.12).frame(width: 63, height: 112)
                .overlay { if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() } }
                .clipShape(.rect(cornerRadius: 8))
                .overlay { if new { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3) } }
            Text(ReelBuilder.clock(Double(pin.start) / 30)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        }
        .help(a?.name ?? "").accessibilityLabel("Kadar \(a?.name ?? "")").accessibilityValue(new ? "Zamenjen" : "")
        .task(id: "\(pin.file)\(pin.sourceIn ?? -1)\(a == nil)") { if let a { image = await Thumbnails.shared.get(a, at: pin.sourceIn.map { $0 + Double(pin.frames) / 60 }) } }
    }
}

struct Swap: View {
    var pin: Pin
    @ObservedObject var reel: Reel
    var done: () -> Void
    var body: some View {
        let list = reel.candidates(for: pin)
        VStack(alignment: .leading, spacing: 12) {
            Text("Zameni kadar na \(ReelBuilder.clock(Double(pin.start) / 30))").font(.headline)
            if list.isEmpty { Text("Nema drugog snimka koji je dovoljno dug za ovo mesto.").foregroundStyle(.secondary) }
            else {
                Button { reel.swap(pin, to: nil); done() } label: { Label("Neka program izabere drugi", systemImage: "shuffle") }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                        ForEach(list) { a in Button { reel.swap(pin, to: a); done() } label: { Choice(asset: a, inUse: reel.pins.contains { $0.file == a.id }) }.buttonStyle(Press()) }
                    }
                }.frame(maxHeight: 300)
            }
        }.padding(16).frame(width: 360)
    }
    struct Choice: View {
        var asset: MediaAsset, inUse: Bool
        @State private var image: CGImage?
        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Color.secondary.opacity(0.12).aspectRatio(3 / 4, contentMode: .fit)
                    .overlay { if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() } }.clipShape(.rect(cornerRadius: 8))
                Text(inUse ? "Već u rilsu" : asset.name).font(.caption2).foregroundStyle(inUse ? .secondary : .primary).lineLimit(1)
            }.help(asset.name).accessibilityLabel(asset.name).task { image = await Thumbnails.shared.get(asset) }
        }
    }
}
