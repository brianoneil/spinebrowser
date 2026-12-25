import SwiftUI
import WebKit

/// On the lower half, keep navigation and scrolling within reach without touching the raised panel.
struct TabletopBrowserControls: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tab = store.focusedTab
        let binding = store.activeSpace.binding
        let ink = binding.ink(p)
        let hasPage = tab?.url != nil
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Button("Back", systemImage: "chevron.left") { store.goBack() }
                    .disabled(!store.canGoBack)
                Button("Forward", systemImage: "chevron.right") {
                    if let tab { store.engine.goForward(tab.id) }
                }
                .disabled(!store.focusedRuntime.canGoForward)
                Button {
                    store.isCommandBarOpen = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                        Text("Search or command").lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(Typeface.row)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .background(p.raised, in: Capsule())
                }
                .buttonStyle(.plain)
                Button("Reload", systemImage: "arrow.clockwise") {
                    if let tab { store.engine.reload(tab.id) }
                }
                .disabled(!hasPage)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(ink)

            if let pair = store.shownPair {
                PairRow(pair: pair, binding: binding)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel(text: store.activeSpace.name, color: binding.secondary(p))
                    Text(tab?.displayTitle ?? "New tab").font(.title2.bold()).lineLimit(2)
                }
            }

            if hasPage && store.focusedReader == nil {
                HStack(spacing: 12) {
                    pageButton("Page up", symbol: "chevron.up", direction: -1)
                    pageButton("Page down", symbol: "chevron.down", direction: 1)
                }
            } else if store.focusedReader != nil {
                Button("Show the page") { store.toggleReader() }.frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 24)
        .padding(.top, 12)
    }

    private func pageButton(_ title: String, symbol: String, direction: CGFloat) -> some View {
        Button {
            #if os(iOS)
            guard let id = store.focusedPane.tabID, let scroll = store.engine.loadedView(id)?.scrollView else { return }
            let top = -scroll.adjustedContentInset.top
            let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            let next = scroll.contentOffset.y + direction * scroll.bounds.height * 0.85
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: max(top, min(next, bottom))), animated: !reduceMotion)
            #endif
        } label: {
            Label(title, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(p.raised, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
        }
        .buttonStyle(.plain)
    }
}
