import SwiftUI
import AutoRilsCore

/// Its own window, so it can stay beside the app while the user follows the steps.
struct TutorialView: View {
    static let folder = Bundle.main.resourceURL?.appendingPathComponent("tutorijal")
    static let steps: [TutorialStep] = folder.flatMap { try? String(contentsOf: $0.appendingPathComponent("TUTORIJAL.md"), encoding: .utf8) }.map(TutorialStep.parse) ?? []
    @AppStorage("tutorialPage") private var page = 0
    @Environment(\.accessibilityReduceMotion) var still
    @Environment(\.dismissWindow) private var dismiss
    var body: some View {
        let all = Self.steps, i = min(max(page, 0), max(0, all.count - 1))
        VStack(spacing: 0) {
            if all.isEmpty { Text("Tutorijal nije u ovoj kopiji programa.").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                ScrollView { Page(step: all[i]).padding(28) }.id(i).transition(.opacity)
                HStack {
                    Button("Nazad") { go(i - 1) }.disabled(i == 0).keyboardShortcut(.leftArrow, modifiers: [])
                    Spacer()
                    HStack(spacing: 7) {
                        ForEach(all.indices, id: \.self) { k in
                            Button { go(k) } label: { Circle().fill(k == i ? Color.accentColor : .secondary.opacity(0.35)).frame(width: 8, height: 8).padding(4).contentShape(.rect) }
                                .buttonStyle(.plain).help(all[k].title).accessibilityLabel(all[k].title).accessibilityAddTraits(k == i ? .isSelected : [])
                        }
                    }
                    Spacer()
                    if i < all.count - 1 { Button("Dalje") { go(i + 1) }.buttonStyle(.borderedProminent).keyboardShortcut(.rightArrow, modifiers: []) }
                    else { Button("Završi") { page = 0; dismiss(id: "tutorial") }.buttonStyle(.borderedProminent) }
                }
                .controlSize(.large).padding(.horizontal, 24).padding(.vertical, 14).background(.bar)
            }
        }
        .frame(minWidth: 480, idealWidth: 600, minHeight: 520, idealHeight: 760)
    }
    func go(_ k: Int) { withAnimation(still ? nil : .easeOut(duration: 0.3)) { page = k } }

    struct Page: View {
        var step: TutorialStep
        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                Text(step.title).font(.title.weight(.semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                if let n = step.image, let u = TutorialView.folder?.appendingPathComponent((n as NSString).lastPathComponent), let i = NSImage(contentsOf: u) {
                    Image(nsImage: i).resizable().scaledToFit().clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
                }
                ForEach(Array(step.lines.enumerated()), id: \.offset) { _, l in
                    if l.hasPrefix("- ") { HStack(alignment: .firstTextBaseline, spacing: 10) { Text("•").foregroundStyle(.secondary); text(String(l.dropFirst(2))) } }
                    else { text(l) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        func text(_ s: String) -> some View {
            Text((try? AttributedString(markdown: s)) ?? AttributedString(s)).font(.title3).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}
