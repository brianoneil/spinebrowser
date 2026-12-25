import SwiftUI

/// The same two buttons sit side by side in a row or stack in the strip, left on top.
struct PairRow: View {
    let pair: TabPair
    let binding: SpaceBinding
    var inStrip = false
    /// A folder card's keyboard or pointer highlight.
    var isLit = false
    /// Its place in Pinned, for VoiceOver's moves. Nil in Today.
    var moves: LineMoves?

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        let focus = store.focusedSide(of: pair)
        Group {
            if inStrip {
                strip(focus: focus)
            } else {
                row(focus: focus)
                    .lineDragSource(.pair(pair.id), payload: pairPayload)
            }
        }
        .contextMenu { PairMenu(pair: pair) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pair")
    }

    private func row(focus: Int?) -> some View {
        let shape = RoundedRectangle(cornerRadius: SpineMetrics.rowRadius, style: .continuous)
        return HStack(spacing: 0) {
            member(0, focus: focus)
            Rectangle()
                .fill(p.isDark ? p.line : binding.secondary(p).opacity(0.25))
                .frame(width: 1, height: 20)
                .accessibilityHidden(true)
            member(1, focus: focus)
        }
        .clipShape(shape)
        .background {
            if focus != nil {
                SpineRowPaper(binding: binding)
            } else {
                if isLit { shape.fill(binding.tint(p)) }
                shape.strokeBorder(binding.secondary(p).opacity(p.isDark ? 0.3 : 0.22), lineWidth: 1)
            }
        }
        .overlay {
            if isLit && focus != nil {
                shape.strokeBorder(binding.ink(p), lineWidth: 1.5).allowsHitTesting(false)
            }
        }
        .contentShape(shape)
    }

    private func strip(focus: Int?) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 12, bottomLeadingRadius: 12,
            bottomTrailingRadius: focus == nil ? 12 : 0, topTrailingRadius: focus == nil ? 12 : 0,
            style: .continuous
        )
        return VStack(spacing: 0) {
            member(0, focus: focus)
            Rectangle()
                .fill(binding.secondary(p).opacity(0.3))
                .frame(width: 16, height: 1)
                .accessibilityHidden(true)
            member(1, focus: focus)
        }
        .background(focus == nil ? binding.tint(p) : p.raised)
        .clipShape(shape)
        .frame(width: SpineMetrics.stripSlotWidth, alignment: .leading)
    }

    @ViewBuilder
    private func member(_ side: Int, focus: Int?) -> some View {
        if let tab = store.tab(id: pair.tabIDs[side]) {
            let selected = focus == side
            let ground = selected ? p.raised : (focus != nil && p.isDark ? p.page : binding.tint(p))
            let badgeFrame = inStrip ? SpineMetrics.touchTarget : 18
            Button {
                store.select(tab.id)
            } label: {
                if inStrip {
                    FaviconView(tab: tab, size: 20)
                        .frame(width: SpineMetrics.touchTarget, height: SpineMetrics.touchTarget)
                        .frame(width: focus == nil ? SpineMetrics.touchTarget : SpineMetrics.stripSlotWidth, alignment: .leading)
                        .contentShape(Rectangle())
                } else {
                    HStack(spacing: 8) {
                        FaviconView(tab: tab, size: 18)
                        Text(tab.displayTitle)
                            .font(selected ? Typeface.rowActive : Typeface.row)
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, SpineMetrics.rowVertical)
                    .padding(.horizontal, SpineMetrics.rowInset)
                    .frame(minHeight: Platform.isMac ? nil : SpineMetrics.touchTarget)
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .pointerLift()
            .background {
                if focus != nil && !selected {
                    if p.isDark { p.page } else { binding.tint(p).opacity(0.4) }
                }
            }
            .overlay(alignment: .leading) {
                if selected { ActiveMark(binding: binding).padding(.leading, 3) }
            }
            .pointerHelp(tab.displayTitle)
            .accessibilityLabel("\(tab.displayTitle), \(side == 0 ? "left" : "right")")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .lineMoveActions(moves)
            .overlay(alignment: .leading) {
                TabSoundBadge(tab: tab, binding: binding, ground: ground)
                    .frame(width: badgeFrame, height: badgeFrame)
                    .padding(.leading, inStrip ? 0 : SpineMetrics.rowInset)
            }
        }
    }

    /// What other apps get when the Pair is dragged out: its two addresses.
    private var pairPayload: String {
        pair.tabIDs.compactMap { store.tab(id: $0).flatMap(store.currentURL(for:))?.absoluteString }.joined(separator: "\n")
    }
}

/// Long-press a Pair: swap, separate, close.
struct PairMenu: View {
    let pair: TabPair
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if store.library.lineContainer(of: pair.id) != nil { MoveLineButtons(lineID: pair.id) }
        Button("Swap sides", systemImage: "arrow.left.arrow.right") {
            withAnimation(Motion.spring(reduce: reduceMotion)) { store.swapSides(of: pair.id) }
        }
        Button("Separate tabs", systemImage: "rectangle.split.2x1.slash") {
            withAnimation(Motion.spring(reduce: reduceMotion)) { store.separate(pair.id) }
        }
        Divider()
        Button("Close both tabs", systemImage: "xmark", role: .destructive) {
            withAnimation(Motion.spring(reduce: reduceMotion)) { store.close(pair: pair.id) }
        }
    }
}
