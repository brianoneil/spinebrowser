import SwiftUI

// MARK: The shape

/// One sheet of paper: the folder's slot in the strip, and the card that grows out of it. The slot
/// is the tab, as on a file folder, so there's no doubt which folder the card belongs to.
///
/// Drawn in the card's own box: the tab runs down the left edge, the card fills the rest.
/// Where the card stands taller than the tab, an inside corner eases the two together.
struct FolderCardShape: Shape {
    var tabTop: CGFloat
    var tabHeight: CGFloat
    var tabWidth: CGFloat
    var cardTop: CGFloat
    var cardHeight: CGFloat
    var cardWidth: CGFloat

    static let corner: CGFloat = 16
    static let tabCorner: CGFloat = 12
    static let fillet: CGFloat = 10
    /// The least the card can stand clear of the tab, above or below: a corner and an inside corner.
    static let clearance = corner + fillet

    typealias Pair = AnimatablePair<CGFloat, CGFloat>

    var animatableData: AnimatablePair<Pair, AnimatablePair<Pair, Pair>> {
        get {
            AnimatablePair(Pair(tabTop, tabHeight), AnimatablePair(Pair(tabWidth, cardTop), Pair(cardHeight, cardWidth)))
        }
        set {
            tabTop = newValue.first.first
            tabHeight = newValue.first.second
            tabWidth = newValue.second.first.first
            cardTop = newValue.second.first.second
            cardHeight = newValue.second.second.first
            cardWidth = newValue.second.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let tabBottom = tabTop + tabHeight
        // The card always covers the tab's own height, so the two can't come apart.
        let top = min(cardTop, tabTop)
        let bottom = max(cardTop + cardHeight, tabBottom)
        let width = max(cardWidth, 0)
        let right = tabWidth + width
        let radius = min(Self.corner, width / 2, (bottom - top) / 2)
        let above = tabTop - top
        let below = bottom - tabBottom

        var corners: [(point: CGPoint, radius: CGFloat)] = [(CGPoint(x: 0, y: tabTop), Self.tabCorner)]
        if above > 0.5 {
            let fillet = min(Self.fillet, above / 2, width)
            corners.append((CGPoint(x: tabWidth, y: tabTop), fillet))
            corners.append((CGPoint(x: tabWidth, y: top), min(radius, above - fillet)))
        }
        corners.append((CGPoint(x: right, y: top), radius))
        corners.append((CGPoint(x: right, y: bottom), radius))
        if below > 0.5 {
            let fillet = min(Self.fillet, below / 2, width)
            corners.append((CGPoint(x: tabWidth, y: bottom), min(radius, below - fillet)))
            corners.append((CGPoint(x: tabWidth, y: tabBottom), fillet))
        }
        corners.append((CGPoint(x: 0, y: tabBottom), Self.tabCorner))

        var path = Path()
        path.move(to: CGPoint(x: 0, y: (tabTop + tabBottom) / 2))
        for (index, corner) in corners.enumerated() {
            let next = corners[(index + 1) % corners.count].point
            if corner.radius < 0.01 {
                path.addLine(to: corner.point)
            } else {
                path.addArc(tangent1End: corner.point, tangent2End: next, radius: corner.radius)
            }
        }
        path.closeSubpath()
        return path
    }
}

// MARK: The layer

/// Sits over the whole window and draws the card of the folder that's out. It keeps the card
/// through its close, so the paper can roll back into the tab before it goes.
struct FolderCardLayer: View {
    let anchors: [UUID: Anchor<CGRect>]

    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The folder on display. It outlives `store.openFolderID` by the length of the close.
    @State private var shown: UUID?
    /// 0: only the tab. 1: the card is all the way out.
    @State private var reveal: CGFloat = 0
    /// The slot turning from cloth to paper.
    @State private var paper: CGFloat = 0
    /// Where the folder was last seen, for the frames after it leaves the strip.
    @State private var lastSlot: CGRect?
    /// The software keyboard's top edge while a folder is being named.
    @State private var keyboardTop: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let slot = shown.flatMap { anchors[$0] }.map { proxy[$0] } ?? lastSlot
            ZStack(alignment: .topLeading) {
                if let shown, let folder = store.folder(id: shown), let slot {
                    // Tap anywhere off the card and it goes back. The strip stays live, so another
                    // folder takes over in one tap.
                    Color.clear
                        .contentShape(Rectangle())
                        .padding(.leading, slot.maxX)
                        .onTapGesture { store.closeFolderCard() }
                        .allowsHitTesting(store.openFolderID != nil && store.drag == nil)
                        .accessibilityHidden(true)

                    // With the keyboard up the card stands on it, so the name being typed stays in view.
                    let covered = keyboardTop.map { max(0, proxy.frame(in: .global).maxY - $0) } ?? 0
                    FolderCard(
                        folder: folder, slot: slot, bounds: proxy.size, covered: covered,
                        isOut: store.openFolderID == shown, reveal: reveal, paper: paper
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: slot) { _, slot in
                if let slot { lastSlot = slot }
            }
        }
        .onChange(of: store.openFolderID, initial: true) { _, target in
            if let target { open(target) } else { close() }
        }
        // Anything that takes the stage puts the card away.
        .onChange(of: store.isCommandBarOpen) { _, open in if open { store.closeFolderCard() } }
        .onChange(of: store.isSidebarOverlayOpen) { _, open in if open { store.closeFolderCard() } }
        .onChange(of: store.isPair) { _, _ in store.closeFolderCard() }
        .keyboardTop($keyboardTop)
        .sensoryFeedback(.selection, trigger: store.openFolderID) { _, target in target != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: store.landings)
    }

    /// The slot turns to paper first, then the card pours out of it. From another folder's card,
    /// the same sheet slides over to the new tab.
    private func open(_ target: UUID) {
        let spring = Motion.spring(reduce: reduceMotion)
        if shown != nil, paper > 0 {
            withAnimation(spring) {
                shown = target
                reveal = 1
                paper = 1
            }
            return
        }
        shown = target
        lastSlot = nil
        if reduceMotion {
            reveal = 1
            withAnimation(.easeOut(duration: 0.2)) { paper = 1 }
            return
        }
        reveal = 0
        withAnimation(.easeOut(duration: 0.12)) { paper = 1 }
        withAnimation(spring.delay(0.06)) { reveal = 1 }
    }

    /// The same path back, faster: the card rolls into the tab, and the tab returns to cloth.
    private func close() {
        guard shown != nil else { return }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.16)) {
                paper = 0
            } completion: {
                finishClosing()
            }
            return
        }
        withAnimation(.timingCurve(0.3, 0, 0.2, 1, duration: 0.22)) {
            reveal = 0
        } completion: {
            guard store.openFolderID == nil else { return }
            withAnimation(.easeOut(duration: 0.1)) {
                paper = 0
            } completion: {
                finishClosing()
            }
        }
    }

    private func finishClosing() {
        guard store.openFolderID == nil else { return }
        shown = nil
        lastSlot = nil
        reveal = 0
        paper = 0
    }
}

// MARK: The card

/// A folder's card: its tab over the strip, its name, and what it holds by name.
private struct FolderCard: View {
    let folder: TabFolder
    /// The folder's slot in the strip, in the layer's space.
    let slot: CGRect
    let bounds: CGSize
    /// How much of the window's foot the keyboard covers.
    var covered: CGFloat = 0
    /// False while the card rolls back in.
    let isOut: Bool
    let reveal: CGFloat
    let paper: CGFloat

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The rows' own height, measured, so the card is exactly as tall as what it holds.
    @State private var measured: [UUID: CGFloat] = [:]

    static let width: CGFloat = 300
    static let margin: CGFloat = 12
    /// The card shows this many rows, then scrolls.
    static let rows = 10

    var body: some View {
        let binding = store.activeSpace.binding
        let mode: SpineState = slot.height > 60 ? .spines : .rail
        let lines = FolderCardLine.lines(of: folder, in: store)
        let width = max(160, min(Self.width, bounds.width - slot.maxX - Self.margin))
        let rowsHeight = measured[folder.id] ?? FolderCardLine.estimatedHeight(lines.count)
        let natural = FolderCardContent.header + 1 + min(rowsHeight, FolderCardLine.estimatedHeight(Self.rows))
        let fit = Self.fit(slot: slot, natural: natural, bounds: bounds, covered: covered)
        let tabTop = slot.minY - fit.top
        let shape = FolderCardShape(
            tabTop: tabTop, tabHeight: slot.height, tabWidth: slot.width,
            // Rolled in, the card is the tab's own height. It grows up, down and out together.
            cardTop: tabTop * (1 - reveal),
            cardHeight: slot.height + (fit.height - slot.height) * reveal,
            cardWidth: width * reveal
        )
        ZStack(alignment: .topLeading) {
            shape
                .fill(p.raised)
                // Night depth comes from the lighter surface, never a shadow.
                .shadow(color: Color(hex: 0x221D18, opacity: p.isDark ? 0 : 0.08), radius: 1, y: 1)
                .shadow(color: Color(hex: 0x221D18, opacity: p.isDark ? 0 : 0.16 * reveal), radius: 20, y: 10)
                .overlay { if p.isDark { shape.stroke(p.line, lineWidth: 1) } }

            FolderCardContent(
                folder: folder, lines: lines, binding: binding, isOut: isOut,
                onMeasure: { height in
                    guard measured[folder.id] != height else { return }
                    // The first measure sets the card. After that it grows and shrinks with its folders.
                    withAnimation(measured[folder.id] == nil ? nil : Motion.spring(reduce: reduceMotion)) {
                        measured[folder.id] = height
                    }
                }
            )
            .id(folder.id)
            // The sheet moves to another folder: its rows arrive as the old ones go, fast enough
            // that nothing is left hanging where the card was.
            .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.07))))
            .frame(width: width, height: fit.height, alignment: .top)
            .padding(.leading, slot.width)
            .clipShape(shape)

            // The tab: the folder's own mark again, on paper now. Tap it to put the card away.
            Button {
                store.closeFolderCard()
            } label: {
                FolderStripLabel(folder: folder, binding: binding, mode: mode, isOpen: isOut, onPaper: true)
                    .frame(width: slot.width, height: slot.height, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { FolderMenu(folder: folder) }
            .offset(y: tabTop)
            .accessibilityLabel("Close \(folder.name)")
        }
        .frame(width: slot.width + width, height: fit.height, alignment: .topLeading)
        .opacity(paper)
        .offset(x: slot.minX, y: fit.top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(folder.name), folder")
        .accessibilityAddTraits(.isModal)
    }

    /// Where the card stands. Its top lines up with the tab unless the window runs out below; then
    /// it rides up. Above and below the tab it's either flush or clear by a full corner. Over a
    /// keyboard it rides up further, and the paper still runs down to its tab behind the keys.
    static func fit(slot: CGRect, natural: CGFloat, bounds: CGSize, covered: CGFloat = 0) -> (top: CGFloat, height: CGFloat) {
        let ceiling = margin
        let floor = max(bounds.height - covered - margin, ceiling + FolderCardContent.header)
        var height = min(max(natural, slot.height), floor - ceiling)
        var top = slot.minY
        if top + height > floor { top = max(ceiling, floor - height) }
        let above = slot.minY - top
        if above > 0, above < FolderCardShape.clearance {
            let raised = slot.minY - FolderCardShape.clearance
            top = raised >= ceiling ? raised : slot.minY
        }
        height = min(height, floor - top)
        let below = top + height - slot.maxY
        if below < 0 {
            height = slot.maxY - top
        } else if below > 0, below < FolderCardShape.clearance {
            let grown = height + FolderCardShape.clearance - below
            height = top + grown <= floor ? grown : slot.maxY - top
        }
        return (top, height)
    }
}

// MARK: What the card holds

/// One row of a card: a tab, a Pair, a folder, or the word for an empty folder.
private struct FolderCardLine: Identifiable {
    enum Kind {
        case tab(BrowserTab)
        case pair(TabPair)
        case folder(TabFolder, count: Int)
        case empty
    }

    let id: UUID
    let kind: Kind
    let depth: Int
    /// The folder this row sits in.
    let parent: UUID

    /// A folder's rows, top to bottom, with the open folders inside it laid out in place.
    @MainActor
    static func lines(of folder: TabFolder, in store: BrowserStore, depth: Int = 0) -> [FolderCardLine] {
        let entries = store.entries(in: folder)
        if entries.isEmpty {
            return [FolderCardLine(id: folder.id.emptyLine, kind: .empty, depth: depth, parent: folder.id)]
        }
        return entries.flatMap { entry -> [FolderCardLine] in
            switch entry {
            case .tab(let tab):
                [FolderCardLine(id: tab.id, kind: .tab(tab), depth: depth, parent: folder.id)]
            case .pair(let pair):
                [FolderCardLine(id: pair.id, kind: .pair(pair), depth: depth, parent: folder.id)]
            case .folder(let inner):
                [FolderCardLine(id: inner.id, kind: .folder(inner, count: store.tabs(in: inner).count), depth: depth, parent: folder.id)]
                    + (inner.isOpen ? lines(of: inner, in: store, depth: depth + 1) : [])
            }
        }
    }

    static let rowHeight: CGFloat = SpineMetrics.rowVertical * 2 + (Platform.isMac ? 18 : 20)
    static let gap: CGFloat = 2
    static let inset: CGFloat = 8

    /// A guess at the rows' height before they've been measured, and the cap past which they scroll.
    static func estimatedHeight(_ count: Int) -> CGFloat {
        CGFloat(count) * rowHeight + CGFloat(max(count - 1, 0)) * gap + inset * 2
    }
}

private extension UUID {
    /// A stable id for the "Empty" row of a folder, distinct from the folder's own.
    var emptyLine: UUID {
        var bytes = uuid
        bytes.15 ^= 0xFF
        return UUID(uuid: bytes)
    }
}

private struct FolderCardContent: View {
    let folder: TabFolder
    let lines: [FolderCardLine]
    let binding: SpaceBinding
    let isOut: Bool
    let onMeasure: (CGFloat) -> Void

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set once the card is on screen, so its rows can arrive one after another.
    @State private var arrived = false
    /// The row under the pointer or the arrow keys.
    @State private var highlight: UUID?
    @State private var isTargeted = false
    @FocusState private var hasKeys: Bool

    /// As tall as a Rail slot, so the folder's name sits on its mark's line.
    static let header: CGFloat = 44

    var body: some View {
        let showing = arrived && isOut
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(p.line)
                .frame(height: 1)
                .padding(.horizontal, FolderCardLine.inset)
            ScrollView {
                VStack(alignment: .leading, spacing: FolderCardLine.gap) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        row(line)
                            .padding(.leading, CGFloat(min(line.depth, FolderRow.deepest)) * 20)
                            .opacity(showing ? 1 : 0)
                            .offset(x: showing || reduceMotion ? 0 : -10)
                            // Rows follow the paper out, a beat apart. They leave together.
                            .animation(
                                showing
                                    ? .easeOut(duration: 0.26).delay(reduceMotion ? 0 : 0.1 + 0.022 * Double(min(index, 12)))
                                    : .easeOut(duration: 0.1),
                                value: showing
                            )
                            .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                }
                .padding(FolderCardLine.inset)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onMeasure($0) }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            if isTargeted {
                p.accentSoft.opacity(0.5).transition(.opacity)
            }
        }
        // A drop anywhere on the card that isn't on a row files in the card's own folder.
        .onDrop(of: SpineDropDelegate.types, delegate: SpineDropDelegate(
            store: store,
            takes: { cargo in
                guard case .folder(let id) = cargo else { return true }
                return !store.library.folderTree(under: id).contains(folder.id)
            },
            over: { _ in
                isTargeted = true
                return true
            },
            left: { isTargeted = false },
            perform: { _, url in
                withAnimation(Motion.spring(reduce: reduceMotion)) { store.drop(url, inFolder: folder.id) }
            }
        ))
        .animation(.easeOut(duration: 0.15), value: isTargeted)
        .focusable()
        .focusEffectDisabled()
        .focused($hasKeys)
        .onKeyPress(.escape) {
            store.closeFolderCard()
            return .handled
        }
        .onKeyPress(.downArrow) { step(1) }
        .onKeyPress(.upArrow) { step(-1) }
        .onKeyPress(.rightArrow) { fold(open: true) }
        .onKeyPress(.leftArrow) { fold(open: false) }
        .onKeyPress(.return) { pick() }
        .onAppear {
            arrived = true
            // The card takes the keys unless a name is being typed.
            if store.renamingFolderID == nil, store.renamingTabID == nil { hasKeys = true }
        }
    }

    private var header: some View {
        let count = store.tabs(in: folder).count
        return HStack(spacing: 10) {
            if store.renamingFolderID == folder.id {
                NameField(folder: folder, font: Typeface.destination)
            } else {
                Text(folder.name)
                    .font(Typeface.destination)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
            }
            Text(TabFolder.countLabel(count))
                .font(Typeface.footnote.monospacedDigit())
                .foregroundStyle(p.textSecondary)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: count)
        }
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .frame(height: Self.header)
        .contentShape(Rectangle())
        .contextMenu { FolderMenu(folder: folder) }
    }

    @ViewBuilder
    private func row(_ line: FolderCardLine) -> some View {
        let isLit = highlight == line.id
        let container = PinnedContainer(spaceID: folder.spaceID, folderID: line.parent)
        let moves = LineMoves(lineID: line.id, container: container, siblings: siblings(of: line))
        let spot = LineDropSpot(lineID: line.id, container: container)
        let gap = FolderCardLine.gap / 2
        switch line.kind {
        case .tab(let tab):
            FolderCardTabRow(tab: tab, binding: binding, isLit: isLit)
                .onHover { over in light(line.id, over) }
                .lineMoveActions(moves)
                .lineDropTarget(spot, gap: gap)
        case .pair(let pair):
            FolderCardPairRow(pair: pair, binding: binding, isLit: isLit)
                .onHover { over in light(line.id, over) }
                .lineDragSource(.pair(pair.id), payload: pair.tabIDs.compactMap {
                    store.tab(id: $0).flatMap(store.currentURL(for:))?.absoluteString
                }.joined(separator: "\n"))
                .lineMoveActions(moves)
                .lineDropTarget(spot, gap: gap)
        case .folder(let inner, let count):
            FolderCardFolderRow(folder: inner, count: count, binding: binding, isLit: isLit)
                .onHover { over in light(line.id, over) }
                .lineDragSource(.folder(inner.id), payload: inner.name, isEnabled: store.renamingFolderID != inner.id)
                .lineMoveActions(moves)
                .lineDropTarget(LineDropSpot(lineID: inner.id, container: container, kind: .folder(inner)), gap: gap)
        case .empty:
            Text("Empty. Drop a tab here.")
                .font(Typeface.footnote)
                .foregroundStyle(p.textSecondary)
                .padding(.horizontal, SpineMetrics.rowInset)
                .frame(maxWidth: .infinity, minHeight: FolderCardLine.rowHeight, alignment: .leading)
                .lineDropTarget(LineDropSpot(lineID: line.parent, container: container, kind: .empty), gap: gap)
        }
    }

    /// The rows that sit in the same folder as this one, in order.
    private func siblings(of line: FolderCardLine) -> [UUID] {
        lines.filter { other in
            if case .empty = other.kind { return false }
            return other.parent == line.parent
        }.map(\.id)
    }

    private func light(_ id: UUID, _ over: Bool) {
        if over {
            highlight = id
        } else if highlight == id {
            highlight = nil
        }
    }

    // MARK: Keys

    /// The rows the arrow keys can land on.
    private var stops: [FolderCardLine] {
        lines.filter { if case .empty = $0.kind { false } else { true } }
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        let stops = stops
        guard !stops.isEmpty else { return .handled }
        let current = stops.firstIndex { $0.id == highlight }
        let next = current.map { min(stops.count - 1, max(0, $0 + delta)) } ?? (delta > 0 ? 0 : stops.count - 1)
        highlight = stops[next].id
        return .handled
    }

    /// Right opens the folder under the keys. Left closes it, or steps out to the folder it's in.
    private func fold(open: Bool) -> KeyPress.Result {
        guard let line = lines.first(where: { $0.id == highlight }) else { return .ignored }
        if case .folder(let inner, _) = line.kind, inner.isOpen != open {
            withAnimation(Motion.spring(reduce: reduceMotion)) { store.setFolder(inner.id, open: open) }
        } else if !open, line.parent != folder.id {
            highlight = line.parent
        }
        return .handled
    }

    private func pick() -> KeyPress.Result {
        guard let line = lines.first(where: { $0.id == highlight }) else { return .ignored }
        switch line.kind {
        case .tab(let tab): store.select(tab.id)
        case .pair(let pair): store.select(pair.tabIDs[0])
        case .folder(let inner, _):
            withAnimation(Motion.spring(reduce: reduceMotion)) { store.setFolder(inner.id, open: !inner.isOpen) }
        case .empty: break
        }
        return .handled
    }
}

// MARK: Rows

/// The ground a card's row sits on: clear, or the binding's cloth under the pointer or the keys.
private struct FolderCardRowGround: ViewModifier {
    let binding: SpaceBinding
    let isLit: Bool
    @Environment(\.palette) private var p

    func body(content: Content) -> some View {
        content
            .padding(.vertical, SpineMetrics.rowVertical)
            .padding(.horizontal, SpineMetrics.rowInset)
            .frame(minHeight: FolderCardLine.rowHeight)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(binding.tint(p))
                    .opacity(isLit ? 1 : 0)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .animation(.easeOut(duration: 0.1), value: isLit)
    }
}

private struct FolderCardTabRow: View {
    let tab: BrowserTab
    let binding: SpaceBinding
    let isLit: Bool

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        let shownIn = store.paneIndex(showing: tab.id)
        let isActive = shownIn != nil
        let isRenaming = store.renamingTabID == tab.id
        let line = HStack(spacing: 10) {
            FaviconView(tab: tab, size: 20)
            if isRenaming {
                NameField(tab: tab, font: Typeface.row)
            } else {
                Text(tab.displayTitle)
                    .font(isActive ? Typeface.rowActive : Typeface.row)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            TabSoundRoom(tab: tab)
        }
        .modifier(FolderCardRowGround(binding: binding, isLit: isLit))
        .overlay(alignment: .leading) {
            if isActive {
                ActiveMark(binding: binding, isFocused: shownIn == store.focusedPaneIndex).padding(.leading, 3)
            }
        }
        // A field can't sit inside a button, so the row steps out of its own while it's named.
        Group {
            if isRenaming {
                line
            } else {
                Button {
                    store.select(tab.id)
                } label: {
                    line
                }
                .buttonStyle(.plain)
                .tabDragSource(tab)
            }
        }
        .overlay(alignment: .trailing) {
            if !isRenaming {
                TabSoundButton(tab: tab, binding: binding)
                    .padding(.trailing, SoundMetrics.rowTrailing(besideClose: false))
            }
        }
        .contextMenu { TabMenu(tab: tab) }
        .accessibilityLabel(tab.accessibleName)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct FolderCardPairRow: View {
    let pair: TabPair
    let binding: SpaceBinding
    let isLit: Bool

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        let tabs = pair.tabIDs.compactMap(store.tab(id:))
        let isShown = store.shownPairID == pair.id
        Button {
            if let first = tabs.first { store.select(first.id) }
        } label: {
            HStack(spacing: 10) {
                HStack(spacing: -6) {
                    ForEach(tabs) { tab in
                        FaviconView(tab: tab, size: 20)
                            .overlay { RoundedRectangle(cornerRadius: 5.2, style: .continuous).strokeBorder(p.raised, lineWidth: 1.5) }
                    }
                }
                Text(tabs.map(\.displayTitle).joined(separator: " and "))
                    .font(isShown ? Typeface.rowActive : Typeface.row)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .modifier(FolderCardRowGround(binding: binding, isLit: isLit))
            .overlay(alignment: .leading) {
                if isShown { ActiveMark(binding: binding).padding(.leading, 3) }
            }
        }
        .buttonStyle(.plain)
        .contextMenu { PairMenu(pair: pair) }
        .accessibilityLabel("Pair: \(tabs.map(\.displayTitle).joined(separator: " and "))")
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

private struct FolderCardFolderRow: View {
    let folder: TabFolder
    let count: Int
    let binding: SpaceBinding
    let isLit: Bool

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isRenaming = store.renamingFolderID == folder.id
        let held = folder.isOpen ? nil : store.shownTab(in: folder.id)
        let line = HStack(spacing: 10) {
            FolderMark(isOpen: folder.isOpen, binding: binding, size: 20, arrivals: store.folderArrivals[folder.id] ?? 0)
                .frame(width: 20, height: 20)
            if isRenaming {
                NameField(folder: folder, font: Typeface.row)
            } else {
                Text(folder.name)
                    .font(folder.isOpen ? Typeface.rowActive : Typeface.row)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let held { FaviconView(tab: held, size: 14) }
            if !isRenaming {
                Text(count == 0 ? "Empty" : "\(count)")
                    .font(Typeface.footnote.monospacedDigit())
                    .foregroundStyle(p.textSecondary)
                    .contentTransition(.numericText())
            }
        }
        .modifier(FolderCardRowGround(binding: binding, isLit: isLit))
        .overlay(alignment: .leading) {
            if held != nil { ActiveMark(binding: binding).padding(.leading, 3) }
        }
        Group {
            if isRenaming {
                line
            } else {
                Button {
                    withAnimation(Motion.spring(reduce: reduceMotion)) { store.setFolder(folder.id, open: !folder.isOpen) }
                } label: {
                    line
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(folder.name), folder")
                .accessibilityValue("\(TabFolder.countLabel(count)), \(folder.isOpen ? "open" : "closed")")
            }
        }
        .contextMenu { FolderMenu(folder: folder) }
    }
}
