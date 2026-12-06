import SwiftUI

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
            let isOpenDisplay = geo.size.width >= Metrics.openMinimumWidth
            // On the cover the Spine only exists as an overlay.
            let state: SpineState = isOpenDisplay ? store.spineState : .hidden
            let resting = Self.width(for: state)
            let spineWidth = dragWidth ?? resting
            let showsSidebar = dragWidth.map { $0 > 168 } ?? (state == .sidebar)
            let showsPair = store.isPair && isOpenDisplay
            let spring = Motion.spring(reduce: reduceMotion)
            let hasFold = Self.hasFold(in: geo)
            // iPad: the cloth runs under the status bar and the window controls; the page sits
            // below the app's own bar. The Duo's system column needs none of this.
            let ownBar = Platform.drawsOwnToolbar
            // The Mac's bar sits in the hidden title bar's row, so that inset isn't added again.
            let top: CGFloat = Platform.isMac ? 0 : insets.top
            // Mac: one page is paper to the window's edges. The Pair keeps its two cards.
            let flush = Platform.isMac && !showsPair
            let corner = geo.containerCornerInsets.topLeading
            // Under the window controls the Space header sits a row below them, not a full corner below.
            let spineTop: CGFloat = Platform.isMac ? 26
                : (ownBar ? max(top + PadToolbar.top, corner.height - 16) : 0)
            // Bent with an article open, Reader takes the whole display: a book when the crease runs
            // down the middle, a page above a console when it runs across.
            let crease = Self.activeCrease(in: geo)
            let reading = isOpenDisplay && !store.isPair
                ? store.focusedTab.flatMap { store.readerSession(for: $0.id)?.isReady == true ? $0 : nil }
                : nil
            // "Hide controls while reading": on the open Duo one page runs under the system column, and
            // the column's glass floats over it. Hidden bars still leave their inset, so it's ignored here.
            let runsUnder = !ownBar && isOpenDisplay && !showsPair && store.settings.hidesControlsWhileReading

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
                        .environment(\.spineTopInset, spineTop)
                    PageArea(
                        spineWidth: spineWidth,
                        joined: !showsSidebar && spineWidth > 0 && !showsPair,
                        showsPair: showsPair,
                        isOpenDisplay: isOpenDisplay,
                        isBent: Self.isBent(in: geo),
                        creaseX: hasFold ? Self.creaseX(in: geo) : nil,
                        flush: flush,
                        runsUnder: runsUnder
                    )
                    .padding(.top, ownBar ? top + PadToolbar.band : 0)
                    .padding(.bottom, ownBar && !Platform.isMac ? 14 : 0)
                    // The bar's buttons sit on the paper.
                    .background(flush ? p.page : .clear)
                }
                .padding(.trailing, runsUnder ? 0 : insets.trailing)
                // Upright, the system bar runs across the top and owns taps there. Flat it's 0.
                // Running under the column, the status steps aside with the controls, and its inset
                // with it. Ignoring it keeps the page still as they come and go.
                .padding(.top, ownBar || runsUnder ? 0 : insets.top)

                if ownBar {
                    PadToolbar(
                        // On the Mac the bar starts clear of the traffic lights.
                        leading: Platform.isMac ? max(spineWidth + 16, 100) : max(spineWidth + 10, corner.width + 8),
                        showsPair: isOpenDisplay
                    )
                    .padding(.top, top + PadToolbar.top)
                }

                edgeHandle(state: state, resting: resting, spineWidth: spineWidth, canResize: isOpenDisplay && !store.isPair)

                if runsUnder {
                    SwipeColumn()
                        .transition(.opacity)
                }

                if !showsSidebar {
                    sidebarOverlay
                        .environment(\.spineTopInset, spineTop)
                        .padding(.top, ownBar || runsUnder ? 0 : insets.top)
                }
                }
            }
            .environment(\.hasFold, hasFold)
            .onChange(of: isOpenDisplay, initial: true) { _, open in
                store.hasRoomForPair = open
                store.hasRoomForSpine = open
                // The Spine takes its place in the row again, so the overlay steps aside.
                if open { store.isSidebarOverlayOpen = false }
            }
            // The cover, the Pair, or the setting turned off: the system's column comes back.
            .onChange(of: runsUnder, initial: true) { _, under in store.setColumnRunsUnder(under) }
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

    static func width(for state: SpineState) -> CGFloat {
        switch state {
        case .sidebar: Metrics.sidebarWidth
        case .spines, .rail: Metrics.stripWidth
        case .hidden: 0
        }
    }

    /// Read the crease from the system's reserved regions; never guess it.
    private static func creaseX(in geo: GeometryProxy) -> CGFloat {
        let division = geo.reservedRegions(kind: .division, options: [.includeInactive]).first
        return division?.frame.midX ?? geo.size.width / 2
    }

    /// The Duo reports its crease, active or not. Anywhere else there's no fold.
    private static func hasFold(in geo: GeometryProxy) -> Bool {
        !geo.reservedRegions(kind: .division, options: [.includeInactive]).isEmpty
    }

    /// The crease while the device is partly folded, in the layout's coordinates.
    private static func activeCrease(in geo: GeometryProxy) -> CGRect? {
        geo.reservedRegions(kind: .division).first?.frame
    }

    /// The division region is only active while the device is partly folded.
    private static func isBent(in geo: GeometryProxy) -> Bool {
        !geo.reservedRegions(kind: .division).isEmpty
    }

    // MARK: Spine

    private func spine(state: SpineState, width: CGFloat, showsSidebar: Bool) -> some View {
        ZStack(alignment: .leading) {
            if showsSidebar {
                SidebarView().transition(.opacity)
            } else if width > 0 {
                StripView(mode: state == .rail ? .rail : store.preferredStrip).transition(.opacity)
            }
        }
        .frame(width: width, alignment: .leading)
        .clipped()
    }

    /// Drag the Spine's right edge to snap between detents: 0 → 56 → 280.
    /// Hidden, the same edge pulls the Sidebar over the page.
    private func edgeHandle(state: SpineState, resting: CGFloat, spineWidth: CGFloat, canResize: Bool) -> some View {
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
                            dragWidth = min(Metrics.sidebarWidth, max(0, resting + value.translation.width))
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
                        let detents: [(CGFloat, SpineState)] = [
                            (0, .hidden), (Metrics.stripWidth, store.preferredStrip), (Metrics.sidebarWidth, .sidebar),
                        ]
                        let target = detents.min { abs($0.0 - projected) < abs($1.0 - projected) }?.1 ?? state
                        withAnimation(spring) {
                            store.setSpine(target)
                            dragWidth = nil
                        }
                    }
            )
            .accessibilityHidden(true)
    }

    /// The full Sidebar sliding over the page with a scrim. It slides away after a pick.
    private var sidebarOverlay: some View {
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
    /// The page runs to the window's edges, with no card around it.
    var flush = false
    /// One page runs under the Duo's system column: square on the right, to the display's edges.
    var runsUnder = false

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
        return PageCard(paneIndex: store.focusedPaneIndex, joined: joined, flush: flush, squareTrailing: runsUnder)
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
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How much of the column shows while a finger moves it. Nil at rest.
    @State private var pull: CGFloat?

    static let width: CGFloat = 84
    static let button: CGFloat = 48
    /// The system centres its controls 48.5pt in from the edge; these sit on the same line.
    static let lead: CGFloat = 11
    /// Below the clock and status ring, which keep the column's top 124pt.
    static let top: CGFloat = 125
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
                icon("Back", "chevron.left", isEnabled: store.canGoBack) {
                    withAnimation(spring) { store.goBack() }
                }
                icon("Forward", "chevron.right", isEnabled: runtime.canGoForward) {
                    if let focusedID { store.engine.goForward(focusedID) }
                }
            }
            .frame(width: Self.button, height: 100)
            .glassEffect(.regular.interactive(), in: Capsule())

            if let url = store.focusedTab.flatMap({ store.currentURL(for: $0) }) {
                ShareLink(item: url) { glyph("square.and.arrow.up", color: p.text) }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .accessibilityLabel("Share")
            } else {
                glyph("square.and.arrow.up", color: p.textTertiary)
                    .glassEffect(.regular, in: Circle())
                    .accessibilityLabel("Share")
                    .accessibilityAddTraits(.isButton)
            }
            circle(store.isPair ? "Close the Pair" : "Open a Pair", "rectangle.split.2x1") {
                withAnimation(spring) { store.togglePair() }
            }

            Spacer(minLength: Self.gap)

            circle("Spine", "sidebar.left") {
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
        .padding(.top, Self.top)
        .padding(.bottom, Self.bottom)
        .frame(width: Self.button)
        .padding(.leading, Self.lead)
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
