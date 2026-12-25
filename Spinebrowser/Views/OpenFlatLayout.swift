import SwiftUI

/// Keep the physical display separate from the width of a resizable desktop window.
/// A closed cover on its side can be wider than an upright inner display.
enum BrowserPosture: Equatable {
    case compact, wide, book, tabletop

    var canSplit: Bool { self == .wide || self == .book }

    static func resolve(width: CGFloat, insets: EdgeInsets, ownBar: Bool,
                        division: CGRect?, bent: Bool) -> Self {
        if ownBar { return width >= Metrics.openMinimumWidth ? .wide : .compact }
        if let division {
            if division.width > division.height { return bent ? .tabletop : .compact }
            return bent ? .book : .wide
        }
        // No inner panel. Count usable width, excluding a side toolbar or camera.
        return width - insets.leading - insets.trailing >= Metrics.openMinimumWidth ? .wide : .compact
    }
}

/// The open display, flat: cloth on the left (the Spine), paper in the middle (pages),
/// the system column on the right. The crease is ignored while flat.
struct OpenFlatLayout: View {
    /// Safe-area insets read outside this view; the trailing inset is the system column.
    let insets: EdgeInsets

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Live Spine width while its edge is being dragged between detents.
    @State private var dragWidth: CGFloat?
    /// How far the overlay Sidebar has been pulled in from the left edge.
    @State private var overlayPull: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let division = geo.reservedRegions(kind: .division, options: [.includeInactive]).first?.frame
            let crease = geo.reservedRegions(kind: .division).first?.frame
            let ownBar = Platform.drawsOwnToolbar
            let posture = BrowserPosture.resolve(width: geo.size.width, insets: insets, ownBar: ownBar,
                                                 division: crease ?? division, bent: crease != nil)
            let isOpenDisplay = posture.canSplit
            let tabletop = posture == .tabletop ? crease : nil
            // On the cover the Spine only exists as an overlay.
            let state: SpineState = isOpenDisplay ? store.spineState : .hidden
            // The docked Sidebar keeps the width it was dragged to, short of crowding the page.
            let widest = Self.widestSidebar(in: geo.size.width)
            let sidebarWidth = min(store.settings.sidebarWidth, widest)
            let resting = Self.width(for: state, sidebar: sidebarWidth)
            let spineWidth = isOpenDisplay ? (dragWidth ?? resting) : 0
            let showsSidebar = isOpenDisplay && (dragWidth.map { $0 > 168 } ?? (state == .sidebar))
            let showsPair = store.isPair && isOpenDisplay
            let spring = Motion.spring(reduce: reduceMotion)
            let hasFold = division != nil
            // iPad: the cloth runs under the status bar and the window controls; the page sits
            // below the app's own bar. The Duo's system column needs none of this.
            // The Mac's bar sits in the hidden title bar's row, so that inset isn't added again.
            let top: CGFloat = Platform.isMac ? 0 : insets.top
            let corner = geo.containerCornerInsets.topLeading
            // Under the window controls the Space header sits a row below them, not a full corner below.
            let spineTop: CGFloat = Platform.isMac ? 26
                : (ownBar ? max(top + PadToolbar.top, corner.height - 16) : 0)
            // Bent with an article open, Reader takes the whole display: a book when the crease runs
            // down the middle, a page above a console when it runs across.
            let reading = crease != nil && !store.isPair
                ? store.focusedTab.flatMap { store.readerSession(for: $0.id)?.isReady == true ? $0 : nil }
                : nil
            // "Hide controls while reading": one page runs under the system's controls, and the app draws
            // its own glass in their place so it can follow a finger. On the Duo, open or closed, that's the
            // column on the right; hidden, it still leaves its inset, so the inset is ignored here. Other
            // phones put their controls in bars across the top and bottom.
            let canDock = isOpenDisplay && reading == nil
            let runsUnder = !ownBar && crease == nil && !store.isPair && insets.leading < 80
                && store.settings.hidesControlsWhileReading
            let hasColumn = Self.hasSystemColumn(insets)
            let barsRunUnder = runsUnder && !hasColumn
            // Mac: one page is paper to the window's edges. The Pair keeps its two cards. A phone's page
            // under its bars goes to the edges too.
            let flush = Platform.isMac && !showsPair || barsRunUnder

            ZStack(alignment: .topLeading) {
                // On the Duo the space's cloth runs behind everything, so the column on the right is
                // part of the binding, not a strip of desk.
                if ownBar {
                    p.desk
                } else {
                    let binding = store.activeSpace.binding
                    LinearGradient(colors: [binding.tint(p), binding.deep(p)], startPoint: .top, endPoint: .bottom)
                }

                if let reading, let crease, crease.height > crease.width {
                    ReaderBook(tab: reading, crease: crease, size: geo.size, trailing: insets.trailing)
                        .transition(.opacity)
                } else if let reading, let crease {
                    ReaderTabletop(tab: reading, crease: crease, size: geo.size, insets: insets)
                        .transition(.opacity)
                } else {
                HStack(spacing: 0) {
                    spine(state: state, width: spineWidth, showsSidebar: showsSidebar)
                        // Beside a phone's page in landscape, the Space header sits below the floating top bar.
                        .environment(\.spineTopInset, barsRunUnder ? SwipeBars.clearance(insets: insets, shown: true) : spineTop)
                    PageArea(
                        spineWidth: spineWidth,
                        joined: !showsSidebar && spineWidth > 0 && !showsPair,
                        showsPair: showsPair,
                        isOpenDisplay: isOpenDisplay,
                        isBent: posture == .book,
                        creaseX: division?.midX,
                        bookRightEdge: posture == .book ? crease?.maxX : nil,
                        flush: flush,
                        runsUnder: runsUnder && hasColumn,
                        // The cover's page is narrow enough that the column would sit on the address and
                        // the command bar, so they keep clear of it while it shows. Open, they're centred
                        // well away from it.
                        chromeTrailing: runsUnder && hasColumn && !isOpenDisplay && !store.isColumnTucked
                            ? SwipeColumn.width : 0,
                        // A phone's address and command bar sit below its top bar while it shows.
                        chromeTop: barsRunUnder ? SwipeBars.clearance(insets: insets, shown: !store.isColumnTucked) : 0
                    )
                    .padding(.top, ownBar ? top + PadToolbar.band : 0)
                    .padding(.bottom, ownBar && !Platform.isMac ? 14 : 0)
                    // The bar's buttons sit on the paper.
                    .background(flush ? p.page : .clear)
                }
                .padding(.bottom, tabletop.map { max(0, geo.size.height - $0.minY) } ?? 0)
                .padding(.trailing, runsUnder && hasColumn ? 0 : insets.trailing)
                // A phone on its side keeps the camera's inset on the left too. The Duo has none there.
                .padding(.leading, ownBar || hasColumn ? 0 : insets.leading)
                // Upright, the system bar runs across the top and owns taps there. Flat it's 0.
                // Running under the column, the status steps aside with the controls, and its inset
                // with it. Ignoring it keeps the page still as they come and go. A phone's page under its
                // bars still starts below the status bar, clear of the camera.
                .padding(.top, ownBar || runsUnder && hasColumn ? 0 : insets.top)

                if let tabletop {
                    TabletopBrowserControls()
                        .padding(.top, tabletop.maxY + 14)
                        .padding(.bottom, max(insets.bottom, 64))
                }

                if ownBar {
                    PadToolbar(
                        // On the Mac the bar starts clear of the traffic lights.
                        leading: Platform.isMac ? max(spineWidth + 16, 100) : max(spineWidth + 10, corner.width + 8),
                        showsPair: isOpenDisplay
                    )
                    .padding(.top, top + PadToolbar.top)
                }

                edgeHandle(state: state, resting: resting, spineWidth: spineWidth, sidebarWidth: sidebarWidth,
                           widest: widest, canResize: isOpenDisplay && !store.isPair)
                    .padding(.leading, ownBar || hasColumn ? 0 : insets.leading)

                if runsUnder {
                    Group {
                        if hasColumn {
                            SwipeColumn(isOpenDisplay: isOpenDisplay)
                        } else {
                            SwipeBars(insets: insets)
                        }
                    }
                    .transition(.opacity)
                }

                // With no Spine on screen, downloads report from the page's lower corner, on the side
                // the Spine comes in from.
                if spineWidth == 0 {
                    // It sits clear of a phone's floating bottom bar, as the overlay Sidebar does.
                    let foot = barsRunUnder && !store.isColumnTucked
                        ? SwipeBars.footClearance(compact: geo.size.width > geo.size.height)
                        : max(insets.bottom, 8) + 12
                    DownloadsDisc()
                        .padding(.leading, (ownBar || hasColumn ? 0 : insets.leading) + 14)
                        .padding(.bottom, Platform.isMac ? 14 : ownBar ? 28 : foot)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }

                }

                if !showsSidebar || reading != nil {
                    // A phone's bottom bar sits over the page, so the Sidebar's field stays above it, and
                    // the Spine button stays in reach to put it away.
                    sidebarOverlay(bottom: ownBar || hasColumn ? 0
                        : barsRunUnder && !store.isColumnTucked
                            ? SwipeBars.footClearance(compact: geo.size.width > geo.size.height)
                            : insets.bottom)
                        // In a narrow iPad or Mac window the Sidebar comes in below the bar, so the Spine
                        // button stays in reach to put it away again.
                        .environment(\.spineTopInset, ownBar && !isOpenDisplay ? 0 : spineTop)
                        .padding(.top, tabletop.map { $0.maxY + 8 } ?? (ownBar ? (isOpenDisplay ? 0 : top + PadToolbar.band)
                            : runsUnder && hasColumn ? 0 : insets.top))
                        .clipped()
                        .padding(.leading, ownBar ? 0 : insets.leading)
                }
            }
            // A folder's card grows out of its slot in the strip, over the page and everything else.
            .overlayPreferenceValue(FolderAnchorKey.self) { anchors in
                FolderCardLayer(anchors: anchors)
            }
            .environment(\.hasFold, hasFold)
            .onChange(of: isOpenDisplay, initial: true) { _, open in store.hasRoomForPair = open }
            .onChange(of: canDock, initial: true) { _, dock in
                store.hasRoomForSpine = dock
                if dock { store.isSidebarOverlayOpen = false }
            }
            .onChange(of: posture) { _, _ in
                dragWidth = nil
                overlayPull = nil
            }
            // The Pair, or the setting turned off: the system's controls come back.
            .onChange(of: runsUnder, initial: true) { _, under in store.setColumnRunsUnder(under) }
            .onChange(of: hasColumn, initial: true) { _, column in store.hasSystemColumn = column }
            .onChange(of: geo.size.width >= Metrics.sidebarMinimumWidth, initial: true) { _, roomy in
                // On iPad a window under 1000pt starts in Spines; widen it and the Sidebar comes back.
                if ownBar { store.fitSpine(roomForSidebar: roomy) }
            }
            .animation(spring, value: store.spineState)
            .animation(spring, value: store.isPair)
            .animation(spring, value: store.isSidebarOverlayOpen)
            .animation(spring, value: store.isCommandBarOpen)
            .animation(spring, value: store.isColumnTucked)
        }
    }

    static func width(for state: SpineState, sidebar: CGFloat) -> CGFloat {
        switch state {
        case .sidebar: sidebar
        case .spines, .rail: Metrics.stripWidth
        case .hidden: 0
        }
    }

    /// The widest the docked Sidebar goes in a window this wide: the page keeps most of the room.
    static func widestSidebar(in width: CGFloat) -> CGFloat {
        let range = Metrics.sidebarWidthRange
        return min(range.upperBound, max(range.lowerBound, width * 0.45))
    }

    /// The Duo lays its toolbar out as a column on the right, open or closed, and keeps its 84pt inset even
    /// while hidden. Other phones run bars across the top and bottom; their side insets stay under 80.
    static func hasSystemColumn(_ insets: EdgeInsets) -> Bool {
        insets.trailing >= 80
    }

    // MARK: Spine

    private func spine(state: SpineState, width: CGFloat, showsSidebar: Bool) -> some View {
        ZStack(alignment: .leading) {
            if showsSidebar {
                // Content follows the edge while it's dragged; narrower than the Sidebar goes, it's clipped.
                SidebarView(width: max(width, Metrics.sidebarWidthRange.lowerBound)).transition(.opacity)
            } else if width > 0 {
                StripView(mode: state == .rail ? .rail : store.preferredStrip).transition(.opacity)
            }
        }
        .frame(width: width, alignment: .leading)
        .clipped()
    }

    /// Drag the Spine's right edge to snap between detents: 0 → 56 → the Sidebar. Released wide enough
    /// for the Sidebar, it stays where it was let go, and keeps that width.
    /// Hidden, the same edge pulls the Sidebar over the page.
    private func edgeHandle(
        state: SpineState, resting: CGFloat, spineWidth: CGFloat, sidebarWidth: CGFloat, widest: CGFloat, canResize: Bool
    ) -> some View {
        let pullsOverlay = state == .hidden || !canResize
        return Color.clear
            .frame(width: 14)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .offset(x: max(0, spineWidth - 6))
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .onChanged { value in
                        if pullsOverlay {
                            overlayPull = min(Metrics.sidebarWidth, max(0, value.translation.width))
                        } else {
                            dragWidth = min(widest, max(0, resting + value.translation.width))
                        }
                    }
                    .onEnded { value in
                        let spring = Motion.spring(reduce: reduceMotion)
                        if pullsOverlay {
                            withAnimation(spring) {
                                store.isSidebarOverlayOpen = value.predictedEndTranslation.width > 110
                                overlayPull = nil
                            }
                            return
                        }
                        let projected = resting + value.predictedEndTranslation.width
                        let released = min(widest, max(0, resting + value.translation.width))
                        let narrowest = Metrics.sidebarWidthRange.lowerBound
                        // Let go wide enough, and not flung toward the strip: the Sidebar takes that width.
                        if released >= narrowest, projected >= narrowest - 40 {
                            withAnimation(spring) {
                                store.updateSettings { $0.sidebarWidth = released }
                                store.setSpine(.sidebar)
                                dragWidth = nil
                            }
                            return
                        }
                        let detents: [(CGFloat, SpineState)] = [
                            (0, .hidden), (Metrics.stripWidth, store.preferredStrip), (sidebarWidth, .sidebar),
                        ]
                        let target = detents.min { abs($0.0 - projected) < abs($1.0 - projected) }?.1 ?? state
                        withAnimation(spring) {
                            store.setSpine(target)
                            dragWidth = nil
                        }
                    }
            )
            #if os(macOS)
            .pointerStyle(canResize && !pullsOverlay ? .frameResize(position: .trailing) : nil)
            #endif
            .accessibilityHidden(true)
    }

    /// The full Sidebar sliding over the page with a scrim. It slides away after a pick.
    private func sidebarOverlay(bottom: CGFloat) -> some View {
        let extent = overlayPull ?? (store.isSidebarOverlayOpen ? Metrics.sidebarWidth : 0)
        let progress = extent / Metrics.sidebarWidth
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 0, bottomLeadingRadius: 0,
            bottomTrailingRadius: Metrics.cardRadius, topTrailingRadius: Metrics.cardRadius, style: .continuous
        )
        return ZStack(alignment: .leading) {
            p.scrim
                .opacity(progress)
                .contentShape(Rectangle())
                .onTapGesture { store.isSidebarOverlayOpen = false }
                .allowsHitTesting(progress > 0.5)
                .accessibilityHidden(progress < 0.5)

            SidebarView()
                .clipShape(shape)
                .padding(.bottom, bottom)
                .shadow(color: Color(hex: 0x221D18, opacity: p.isDark ? 0 : 0.16 * progress), radius: 20, x: 8)
                .offset(x: extent - Metrics.sidebarWidth - (progress == 0 ? 40 : 0))
                .gesture(
                    DragGesture(minimumDistance: 16)
                        .onChanged { value in
                            guard value.translation.width < 0 else { return }
                            overlayPull = max(0, Metrics.sidebarWidth + value.translation.width)
                        }
                        .onEnded { value in
                            withAnimation(Motion.spring(reduce: reduceMotion)) {
                                if value.predictedEndTranslation.width < -90 { store.isSidebarOverlayOpen = false }
                                overlayPull = nil
                            }
                        }
                )
                .accessibilityHidden(progress == 0)
        }
    }
}

/// Paper between the Spine and the system column: one page, or the Pair split on the crease.
private struct PageArea: View {
    let spineWidth: CGFloat
    let joined: Bool
    let showsPair: Bool
    let isOpenDisplay: Bool
    /// Partly folded. The divider locks to the fold.
    let isBent: Bool
    /// The crease's x in the layout's coordinate space. Nil without a fold: the middle of the page
    /// row stands in for it.
    let creaseX: CGFloat?
    let bookRightEdge: CGFloat?
    /// The page runs to the window's edges, with no card around it.
    var flush = false
    /// One page runs under the Duo's system column: square on the right, to the display's edges.
    var runsUnder = false
    /// The floating column's width over the card's right side, while it shows.
    var chromeTrailing: CGFloat = 0
    /// How far down the floating top bar reaches over the card, while it shows.
    var chromeTop: CGFloat = 0

    @Environment(BrowserStore.self) private var store
    /// The divider's position while a finger moves it. The store only hears where it comes to rest.
    @State private var liveDivider: CGFloat?

    private static let trailing: CGFloat = 8
    /// On the Duo the page sits 8pt into the cloth on every side; under the iPad's bar it keeps 10.
    private static let gutter: CGFloat = Platform.drawsOwnToolbar ? 10 : 8
    /// Neither window of the Pair gets narrower than this.
    private static let minimumWindow: CGFloat = 240

    var body: some View {
        GeometryReader { geo in
            // This view starts where the Spine ends, so the crease moves left by the Spine's width.
            let foldX = creaseX.map { $0 - spineWidth }
            Group {
                if showsPair {
                    pair(width: geo.size.width, foldX: foldX)
                } else {
                    single(width: geo.size.width, foldX: foldX)
                }
            }
            // The Mac's bar already gives the Pair its gap above.
            .padding(.top, flush || runsUnder || Platform.isMac ? 0 : Self.gutter)
            .padding(.bottom, flush || runsUnder ? 0 : (Platform.isMac ? 8 : Self.gutter))
        }
    }

    // MARK: The Pair

    private func pair(width: CGFloat, foldX crease: CGFloat?) -> some View {
        let gutter = Metrics.pairGutter
        let lead: CGFloat = spineWidth > 0 ? 8 : Self.gutter
        let end = width - Self.trailing
        // The detent: the fold on the Duo, the even split everywhere else.
        let foldX = crease ?? (lead + end) / 2
        let range = (lead + Self.minimumWindow + gutter / 2)...max(lead + Self.minimumWindow + gutter / 2, end - Self.minimumWindow - gutter / 2)
        let rested = store.pairSplit.map { lead + CGFloat($0) * (end - lead) } ?? foldX
        // The gutter sits on the crease, so the crease hides in it. Bent, it can't leave.
        let dividerX = isBent ? foldX : min(range.upperBound, max(range.lowerBound, liveDivider ?? rested))
        let leftWidth = dividerX - gutter / 2 - lead
        return HStack(spacing: gutter) {
            PageCard(paneIndex: 0).frame(width: leftWidth)
            PageCard(paneIndex: 1)
        }
        .padding(.leading, lead)
        .padding(.trailing, Self.trailing)
        .overlay {
            if !isBent {
                PairDivider(x: dividerX, foldX: foldX, range: range) { live in
                    liveDivider = live
                } onRest: { position in
                    liveDivider = nil
                    store.setPairSplit(position.map { Double(($0 - lead) / (end - lead)) })
                }
            }
        }
    }

    // MARK: One page

    private func single(width: CGFloat, foldX crease: CGFloat?) -> some View {
        let lead: CGFloat = joined || flush ? 0 : Self.gutter
        let trailing: CGFloat = flush || runsUnder ? 0 : Self.trailing
        let foldX = crease ?? (lead + width - trailing) / 2
        return PageCard(
            paneIndex: store.focusedPaneIndex, joined: joined, flush: flush,
            squareTrailing: runsUnder, chromeTrailing: chromeTrailing, chromeTop: chromeTop,
            compactPair: store.isPair,
            commandLeading: bookRightEdge.map { max(0, $0 - spineWidth - lead) } ?? 0
        )
            .overlay(alignment: .leading) {
                // A tab carried over the page can start a Pair on either side of the fold.
                if isOpenDisplay, case let .tab(tabID) = store.drag, store.focusedPane.tabID != tabID {
                    // Each target insets its zone 12pt, so the two meet in a gap centred on the fold.
                    HStack(spacing: 0) {
                        TabDropTarget(label: "Open on the left") { store.drop(tab: $0, onSide: 0) }
                            .frame(width: max(0, foldX - lead))
                        TabDropTarget(label: "Open on the right") { store.drop(tab: $0, onSide: 1) }
                    }
                }
            }
            .overlay {
                // On a single page the Glance takes the far side of the fold, so the page you were
                // reading stays in view. On the cover it takes the page.
                GeometryReader { card in
                    let start = foldX - lead + Metrics.pairGutter / 2
                    GlanceOverlay(
                        region: isOpenDisplay
                            ? CGRect(x: start, y: 0, width: max(0, card.size.width - start), height: card.size.height)
                            : nil
                    )
                }
            }
            .padding(.leading, lead)
            .padding(.trailing, trailing)
    }
}

/// "Hide controls while reading": the column's controls, drawn by the app so they can follow a finger.
/// Swipe them off to the right and they stay off, like a hidden Spine; pull in from the right edge, or
/// tap the grabber left there, and they come back. They sit where the system puts its own.
private struct SwipeColumn: View {
    /// The open display or the cover. The cover's column sets its controls lower, below the camera.
    let isOpenDisplay: Bool

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How much of the column shows while a finger moves it. Nil at rest.
    @State private var pull: CGFloat?

    static let width: CGFloat = 84
    static let button: CGFloat = 48
    /// The system centres its controls 48.5pt in from the edge open, 48pt on the cover; these sit on
    /// the same line.
    private var lead: CGFloat { isOpenDisplay ? 11 : 12 }
    /// Below the clock and status ring, which keep the open column's top 124pt. The cover's camera sits
    /// above them there, so its controls start 174pt down.
    private var top: CGFloat { isOpenDisplay ? 125 : 174 }
    static let bottom: CGFloat = 24
    static let gap: CGFloat = 12

    var body: some View {
        let shown = pull ?? (store.isColumnTucked ? 0 : Self.width)
        let progress = shown / Self.width
        ZStack(alignment: .trailing) {
            controls
                // Reduce Motion: no slide, the controls fade in place.
                .offset(x: reduceMotion ? 0 : Self.width - shown)
                .opacity(reduceMotion ? progress : 1)
                .allowsHitTesting(progress > 0.5)
                .accessibilityHidden(store.isColumnTucked)
            if store.isColumnTucked || pull != nil {
                edge
                    .opacity(1 - progress)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .ignoresSafeArea()
    }

    // MARK: The controls

    private var controls: some View {
        let spring = Motion.spring(reduce: reduceMotion)
        let runtime = store.focusedRuntime
        let focusedID = store.focusedPane.tabID
        return VStack(spacing: Self.gap) {
            VStack(spacing: 4) {
                icon(store.paneAction("Back"), "chevron.left", isEnabled: store.canGoBack) {
                    withAnimation(spring) { store.goBack() }
                }
                icon(store.paneAction("Forward"), "chevron.right", isEnabled: runtime.canGoForward) {
                    if let focusedID { store.engine.goForward(focusedID) }
                }
            }
            .frame(width: Self.button, height: 100)
            .glassEffect(.regular.interactive(), in: Capsule())

            if let url = store.focusedTab.flatMap({ store.currentURL(for: $0) }) {
                ShareLink(item: url) { glyph("square.and.arrow.up", color: p.text) }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .accessibilityLabel(store.paneAction("Share page"))
            } else {
                glyph("square.and.arrow.up", color: p.textTertiary)
                    .glassEffect(.regular, in: Circle())
                    .accessibilityLabel(store.paneAction("Share page"))
                    .accessibilityAddTraits(.isButton)
            }
            circle(store.pairAction, store.pairSymbol) {
                withAnimation(spring) { store.togglePair() }
            }

            Spacer(minLength: Self.gap)

            circle(store.spineAction, "sidebar.left") {
                withAnimation(spring) { store.cycleSpine() }
            }
            // The one verdigris button.
            Button {
                withAnimation(spring) { _ = store.newTab() }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(width: Self.button, height: Self.button)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(p.accent).interactive(), in: Circle())
            .accessibilityLabel("New tab")
        }
        .padding(.top, top)
        .padding(.bottom, Self.bottom)
        .frame(width: Self.button)
        .padding(.leading, lead)
        .frame(width: Self.width, alignment: .leading)
        .frame(maxHeight: .infinity)
        // The whole column takes the swipe, between the buttons as well as on them.
        .contentShape(Rectangle())
        .gesture(pushOff)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Hide controls") { settle(open: false) }
    }

    private func glyph(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(color)
            .frame(width: Self.button, height: Self.button)
    }

    private func icon(_ label: String, _ symbol: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(symbol, color: isEnabled ? p.text : p.textTertiary) }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .accessibilityLabel(label)
    }

    private func circle(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(symbol, color: p.text) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel(label)
    }

    // MARK: The edge

    /// Tucked away, the right edge pulls the controls back in. A grabber marks it, in the right thumb's reach.
    private var edge: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .frame(width: 18)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                Capsule()
                    .fill(p.textTertiary.opacity(0.75))
                    .overlay(Capsule().strokeBorder(p.page.opacity(0.6), lineWidth: 1))
                    .frame(width: 6, height: 44)
                    .frame(width: 28, height: 88)
                    .contentShape(Rectangle())
                    .onTapGesture { settle(open: true) }
                    .offset(y: geo.size.height * 0.62 - 44)
                    .accessibilityElement()
                    .accessibilityLabel("Show controls")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { settle(open: true) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .frame(width: 28)
        .gesture(pullIn)
    }

    // MARK: Gestures

    private var pullIn: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                pull = min(Self.width, max(0, -value.translation.width))
            }
            .onEnded { value in
                settle(open: -value.predictedEndTranslation.width > Self.width / 2)
            }
    }

    private var pushOff: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                pull = min(Self.width, max(0, Self.width - value.translation.width))
            }
            .onEnded { value in
                settle(open: value.predictedEndTranslation.width < Self.width / 2)
            }
    }

    private func settle(open: Bool) {
        withAnimation(Motion.spring(reduce: reduceMotion)) {
            store.setColumnTucked(!open)
            pull = nil
        }
    }
}

/// "Hide controls while reading" on a phone without the Duo's column: the system's top and bottom bars,
/// drawn by the app in the same places so they can follow a finger. Swipe the top bar up or the bottom
/// bar down and both step away, with the status bar; tap or pull up the grabber left at the foot to
/// bring them back.
private struct SwipeBars: View {
    /// Safe-area insets with the system's bars hidden: the status bar and the home indicator.
    let insets: EdgeInsets

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// How much of the bars show while a finger moves them, 0 to 1. Nil at rest.
    @State private var pull: CGFloat?

    /// The top bar's buttons, as the system draws them.
    static let topButton: CGFloat = 44
    static let gap: CGFloat = 12
    /// How far a swipe carries the bars off.
    static let travel: CGFloat = 120

    /// The top bar sits on the status bar's foot. In landscape there's no status bar; it keeps 24pt.
    static func barTop(_ insets: EdgeInsets) -> CGFloat { max(insets.top, 24) }

    /// How far the top bar reaches into the page, which starts below the status bar: the address and
    /// command bar sit below it. Tucked away, nothing.
    static func clearance(insets: EdgeInsets, shown: Bool) -> CGFloat {
        shown ? max(0, barTop(insets) + topButton - insets.top) : 0
    }

    /// How far up the bottom bar reaches, with a gap above it.
    static func footClearance(compact: Bool) -> CGFloat {
        compact ? 24 + 44 + gap : 28 + 48 + gap
    }

    /// The system pulls its bar items 24pt into a landscape phone's side insets, and keeps 16pt otherwise.
    private func margin(_ inset: CGFloat) -> CGFloat { max(16, inset - 24) }
    /// Landscape squeezes the bottom bar: 44pt buttons 24pt up, against 48pt and 28pt upright.
    private var isCompact: Bool { verticalSizeClass == .compact }
    private var bottomButton: CGFloat { isCompact ? 44 : 48 }
    private var bottom: CGFloat { isCompact ? 24 : 28 }

    var body: some View {
        let progress = pull ?? (store.isColumnTucked ? 0 : 1)
        let hidden = 1 - progress
        ZStack {
            // Reduce Motion: no slide, the bars fade in place.
            topBar
                .offset(y: reduceMotion ? 0 : -hidden * (Self.barTop(insets) + Self.topButton + 8))
                .opacity(reduceMotion ? progress : 1)
                .frame(maxHeight: .infinity, alignment: .top)
            bottomBar
                .offset(y: reduceMotion ? 0 : hidden * (bottom + bottomButton + 8))
                .opacity(reduceMotion ? progress : 1)
                .frame(maxHeight: .infinity, alignment: .bottom)
            if store.isColumnTucked || pull != nil {
                grabber
                    .opacity(hidden)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: The bars

    private var topBar: some View {
        let spring = Motion.spring(reduce: reduceMotion)
        let runtime = store.focusedRuntime
        let focusedID = store.focusedPane.tabID
        return HStack(spacing: Self.gap) {
            HStack(spacing: 8) {
                icon(store.paneAction("Back"), "chevron.left", isEnabled: store.canGoBack) {
                    withAnimation(spring) { store.goBack() }
                }
                icon(store.paneAction("Forward"), "chevron.right", isEnabled: runtime.canGoForward) {
                    if let focusedID { store.engine.goForward(focusedID) }
                }
            }
            .glassEffect(.regular.interactive(), in: Capsule())

            Spacer(minLength: 0)

            if let url = store.focusedTab.flatMap({ store.currentURL(for: $0) }) {
                ShareLink(item: url) { glyph("square.and.arrow.up", color: p.text, size: Self.topButton) }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .accessibilityLabel(store.paneAction("Share page"))
            } else {
                glyph("square.and.arrow.up", color: p.textTertiary, size: Self.topButton)
                    .glassEffect(.regular, in: Circle())
                    .accessibilityLabel(store.paneAction("Share page"))
                    .accessibilityAddTraits(.isButton)
            }
            circle(store.pairAction, store.pairSymbol, size: Self.topButton) {
                withAnimation(spring) { store.togglePair() }
            }
        }
        .padding(.leading, margin(insets.leading))
        .padding(.trailing, margin(insets.trailing))
        .padding(.top, Self.barTop(insets))
        .contentShape(Rectangle())
        .gesture(pushOff(direction: -1))
        .allowsHitTesting(!store.isColumnTucked)
        .accessibilityElement(children: .contain)
        .accessibilityHidden(store.isColumnTucked)
        .accessibilityAction(named: "Hide controls") { settle(open: false) }
    }

    private var bottomBar: some View {
        let spring = Motion.spring(reduce: reduceMotion)
        return HStack(spacing: Self.gap) {
            circle(store.spineAction, "sidebar.left", size: bottomButton) {
                withAnimation(spring) { store.cycleSpine() }
            }
            // The one verdigris button.
            Button {
                withAnimation(spring) { _ = store.newTab() }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(width: bottomButton, height: bottomButton)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(p.accent).interactive(), in: Circle())
            .accessibilityLabel("New tab")
        }
        .padding(.bottom, bottom)
        .contentShape(Rectangle())
        .gesture(pushOff(direction: 1))
        .allowsHitTesting(!store.isColumnTucked)
        .accessibilityElement(children: .contain)
        .accessibilityHidden(store.isColumnTucked)
        .accessibilityAction(named: "Hide controls") { settle(open: false) }
    }

    private func glyph(_ symbol: String, color: Color, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
    }

    private func icon(_ label: String, _ symbol: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(symbol, color: isEnabled ? p.text : p.textTertiary, size: Self.topButton) }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .accessibilityLabel(label)
    }

    private func circle(_ label: String, _ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(symbol, color: p.text, size: size) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel(label)
    }

    // MARK: The grabber

    /// Tucked away, a grabber at the foot brings the bars back: tap it or pull it up. It sits above the
    /// home indicator, clear of the system's own swipe.
    private var grabber: some View {
        Capsule()
            .fill(p.textTertiary.opacity(0.75))
            .overlay(Capsule().strokeBorder(p.page.opacity(0.6), lineWidth: 1))
            .frame(width: 44, height: 6)
            .frame(width: 120, height: 32)
            .contentShape(Rectangle())
            .onTapGesture { settle(open: true) }
            .gesture(pullIn)
            .padding(.bottom, max(insets.bottom, 12) + 8)
            .accessibilityElement()
            .accessibilityLabel("Show controls")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { settle(open: true) }
    }

    // MARK: Gestures

    /// A swipe toward the bar's own edge: up for the top bar (-1), down for the bottom bar (1). The
    /// bars sit close to the display's edges, so a short flick is enough.
    private func pushOff(direction: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                pull = min(1, max(0, 1 - direction * value.translation.height / Self.travel))
            }
            .onEnded { value in
                settle(open: direction * value.predictedEndTranslation.height < Self.travel / 4)
            }
    }

    private var pullIn: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                pull = min(1, max(0, -value.translation.height / Self.travel))
            }
            .onEnded { value in
                settle(open: -value.predictedEndTranslation.height > Self.travel / 2)
            }
    }

    private func settle(open: Bool) {
        withAnimation(Motion.spring(reduce: reduceMotion)) {
            store.setColumnTucked(!open)
            pull = nil
        }
    }
}
