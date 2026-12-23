import SwiftUI

/// Stand-ins for the few macOS 14 views and modifiers, so the app also runs on macOS 13.
struct EmptyNotice<Actions: View>: View {
    var title: String, icon: String, text: String
    @ViewBuilder var actions: Actions
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 10) { actions }.padding(.top, 6)
        }.frame(maxWidth: 420).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// A form inside a page needs no margin of its own; macOS 13 has no way to switch it off.
    @ViewBuilder func noContentMargins() -> some View {
        if #available(macOS 14, *) { contentMargins(.all, 0, for: .scrollContent) } else { self }
    }
}
