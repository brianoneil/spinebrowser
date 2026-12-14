import SwiftUI

/// A bookmarklet's icon: a quiet tile with a script glyph where a site's letter would sit. It has
/// no site to take an icon from, and no brand colour to borrow.
struct BookmarkletGlyph: View {
    let size: CGFloat
    @Environment(\.palette) private var p

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            p.sunken
            Image(systemName: "curlybraces")
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(p.textSecondary)
        }
        .overlay { shape.strokeBorder(p.line, lineWidth: 1) }
    }
}

/// The sign a bookmarklet ran: its icon swells and flushes with the accent for a beat, and on iOS
/// a light tap. Reduce Motion drops the swell and keeps the flush.
private struct BookmarkletPulse: ViewModifier {
    let isBookmarklet: Bool
    let runs: Int
    let size: CGFloat

    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if isBookmarklet {
            content
                .keyframeAnimator(initialValue: 0.0, trigger: runs) { icon, lit in
                    icon
                        .overlay {
                            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                                .fill(p.accent.opacity(0.4 * lit))
                                .allowsHitTesting(false)
                        }
                        .scaleEffect(reduceMotion ? 1 : 1 + 0.18 * lit)
                } keyframes: { _ in
                    CubicKeyframe(1.0, duration: 0.14)
                    CubicKeyframe(0.0, duration: 0.3)
                }
                #if os(iOS)
                .sensoryFeedback(.impact(weight: .light), trigger: runs)
                #endif
        } else {
            content
        }
    }
}

extension View {
    /// Pulses once each time `runs` goes up. Does nothing for a tab that isn't a bookmarklet.
    func bookmarkletPulse(isBookmarklet: Bool, runs: Int, size: CGFloat) -> some View {
        modifier(BookmarkletPulse(isBookmarklet: isBookmarklet, runs: runs, size: size))
    }
}

/// Long-press a bookmarklet: run it, keep it somewhere else, remove it. No Unpin (it can't live in
/// Today), no Pair, nothing that assumes a page.
struct BookmarkletMenu: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store

    var body: some View {
        Button("Run", systemImage: "play") { store.select(tab.id) }

        switch tab.tier {
        case .essential:
            Button("Move to Pinned in \(store.activeSpace.name)", systemImage: "pin") {
                store.setTier(.pinned, for: tab.id)
            }
        case .pinned, .today:
            Button("Move to Essentials", systemImage: "square.grid.2x2") { store.setTier(.essential, for: tab.id) }
        }

        if tab.tier != .essential {
            TabFolderMenu(tab: tab)
            let others = store.spaces.filter { $0.id != tab.spaceID }
            if !others.isEmpty {
                Menu("Move to space", systemImage: "arrow.right.square") {
                    ForEach(others) { space in
                        Button("\(space.emoji) \(space.name)") { store.move(tab.id, toSpace: space.id) }
                    }
                }
            }
        }

        Divider()
        Button("Remove bookmarklet", systemImage: "trash", role: .destructive) { store.close(tab.id) }
    }
}
