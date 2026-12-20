import SwiftUI
import UniformTypeIdentifiers

// Reordering by drag. Rows in Pinned (the Sidebar, its open folders, a folder's card) and the
// Essentials grid each take drops of their own. SwiftUI hands a drop to the innermost destination
// under the finger, so a row wins over the section around it, and a folder's row over its card.
// Every target accepts the same things as the one around it, so none has to hand a drop outward.

// MARK: What's in flight

extension DragCargo {
    /// The line a tab, Pair or folder in flight stands for. Nil for something from a page.
    var lineID: UUID? {
        switch self {
        case .tab(let id), .folder(let id), .pair(let id): id
        case .web: nil
        }
    }
}

/// The rules of one drop target, for `onDrop(of:delegate:)`. What's in flight inside the app is
/// known by `store.drag`, and its payload is only for other apps. A link from a page or another app
/// arrives as a URL, loaded after the drop.
struct SpineDropDelegate: DropDelegate {
    let store: BrowserStore
    /// Whether this target takes the tab, Pair or folder in flight.
    var takes: (DragCargo) -> Bool = { _ in true }
    /// Whether it takes a link from a page or another app.
    var takesLinks = true
    /// The finger came over the target, or moved on it. Return false where a drop isn't allowed.
    var over: (CGPoint) -> Bool = { _ in true }
    var left: () -> Void = {}
    /// Lands the drop: nil for what's in flight in the app, the link otherwise.
    let perform: (CGPoint, URL?) -> Void

    /// Tabs carry their address; folders and Pairs carry text.
    static let types: [UTType] = [.url, .plainText]

    private var inApp: DragCargo? {
        guard let drag = store.drag, drag.lineID != nil else { return nil }
        return drag
    }

    func validateDrop(info: DropInfo) -> Bool {
        // Nothing crosses between a private window and an ordinary one.
        if store.refusesDrop { return false }
        if let cargo = inApp { return takes(cargo) }
        return takesLinks && info.hasItemsConforming(to: [.url])
    }

    func dropEntered(info: DropInfo) {
        _ = over(info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard over(info.location) else { return DropProposal(operation: .forbidden) }
        return DropProposal(operation: inApp == nil ? .copy : .move)
    }

    func dropExited(info: DropInfo) {
        left()
    }

    func performDrop(info: DropInfo) -> Bool {
        let point = info.location
        let allowed = over(point)
        left()
        guard allowed else { return false }
        if inApp != nil {
            perform(point, nil)
            return true
        }
        guard let provider = info.itemProviders(for: [.url]).first else { return false }
        _ = provider.loadTransferable(type: URL.self) { result in
            guard case .success(let url) = result else { return }
            Task { @MainActor in perform(point, url) }
        }
        return true
    }
}

// MARK: Picking up a folder or a Pair

extension View {
    /// Lets a folder or a Pair be picked up as one line of Pinned. Other apps receive `payload` as text.
    func lineDragSource(_ cargo: DragCargo, payload: String, isEnabled: Bool = true) -> some View {
        modifier(LineDragSource(cargo: cargo, payload: payload, isEnabled: isEnabled))
    }
}

private struct LineDragSource: ViewModifier {
    let cargo: DragCargo
    let payload: String
    let isEnabled: Bool
    @Environment(BrowserStore.self) private var store

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .draggable(payload)
                .onDragSessionUpdated { session in
                    switch session.phase {
                    case .initial, .active:
                        store.beginDrag(cargo)
                    case .ending, .ended, .dataTransferCompleted:
                        store.endDrag(cargo)
                    @unknown default:
                        store.endDrag(cargo)
                    }
                }
        } else {
            content
        }
    }
}

// MARK: The mark

/// Where a dragged line will land: an accent rule with a ring at its head.
struct InsertionMark: View {
    var vertical = false
    @Environment(\.palette) private var p

    var body: some View {
        Group {
            if vertical {
                VStack(spacing: 0) {
                    ring
                    Capsule().fill(p.accent).frame(width: 2).frame(maxHeight: .infinity)
                }
                .frame(width: 7)
            } else {
                HStack(spacing: 0) {
                    ring
                    Capsule().fill(p.accent).frame(height: 2).frame(maxWidth: .infinity)
                }
                .frame(height: 7)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .transition(.opacity)
    }

    private var ring: some View {
        Circle().strokeBorder(p.accent, lineWidth: 2).frame(width: 7, height: 7)
    }
}

/// A folder under the finger: soft accent paper and a dashed accent edge.
struct FolderTargetLook: View {
    let radius: CGFloat
    @Environment(\.palette) private var p

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(p.accentSoft.opacity(0.55))
            .overlay { shape.strokeBorder(p.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

// MARK: Dropping between lines

/// The row a drop lands beside, and what its parts mean.
struct LineDropSpot: Equatable {
    enum Kind: Equatable {
        /// A tab or a Pair: the top half drops above it, the bottom half below.
        case line
        /// A folder's own row. The top quarter drops above it and the middle files into it. The
        /// bottom quarter drops below it, or at the head of what it holds while it's open.
        case folder(TabFolder)
        /// The word for an empty folder: anywhere on it files into that folder.
        case empty
    }

    /// The line this row stands for. For `.empty`, the folder that's empty.
    let lineID: UUID
    /// The container the row sits in.
    let container: PinnedContainer
    var kind: Kind = .line
}

/// Where on a row the finger is.
enum RowDropZone: Equatable {
    case above, into, below
}

extension View {
    /// Makes a row of Pinned a place to drop between lines. `gap` is half the space between rows: the
    /// target reaches into it, so no drop falls between two rows to the section around them.
    func lineDropTarget(_ spot: LineDropSpot, gap: CGFloat = 1, radius: CGFloat = 10) -> some View {
        modifier(LineDropTarget(spot: spot, gap: gap, radius: radius))
    }
}

private struct LineDropTarget: ViewModifier {
    let spot: LineDropSpot
    let gap: CGFloat
    let radius: CGFloat

    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the finger is, and whether a drop there would change anything.
    @State private var zone: RowDropZone?
    @State private var shows = false
    @State private var forbidden = false
    @State private var height: CGFloat = 0

    /// How far rows part to make room for what's coming.
    static let room: CGFloat = 10

    func body(content: Content) -> some View {
        let above = shows && zone == .above
        let below = shows && zone == .below
        content
            .overlay {
                if shows, zone == .into { FolderTargetLook(radius: radius) }
            }
            .padding(.top, above ? Self.room : 0)
            .padding(.bottom, below ? Self.room : 0)
            .overlay(alignment: .top) {
                if above { InsertionMark().offset(y: Self.room / 2 - 3.5) }
            }
            .overlay(alignment: .bottom) {
                if below { InsertionMark().offset(y: -(Self.room / 2 - 3.5)) }
            }
            .padding(.vertical, gap)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .onDrop(of: SpineDropDelegate.types, delegate: SpineDropDelegate(
                store: store,
                over: { point in hover(at: point) },
                left: { leave() },
                perform: { point, url in land(at: point, url: url) }
            ))
            .padding(.vertical, -gap)
            .animation(Motion.spring(reduce: reduceMotion), value: zone)
            .animation(Motion.spring(reduce: reduceMotion), value: shows)
    }

    /// The zone under a point. The room a row has made counts as part of the side it opened on,
    /// so the row can't flicker between zones as it parts.
    private func zone(at point: CGPoint) -> RowDropZone {
        if case .empty = spot.kind { return .into }
        let top = gap + (shows && zone == .above ? Self.room : 0)
        let bottom = gap + (shows && zone == .below ? Self.room : 0)
        let span = max(height - top - bottom, 1)
        let y = point.y - top
        guard case .folder = spot.kind else { return y < span / 2 ? .above : .below }
        if y < span * 0.25 { return .above }
        if y > span * 0.75 { return .below }
        return .into
    }

    /// Where a drop in a zone goes. Nil for filing into a folder, which `drop(_:inFolder:)` does.
    private func place(for zone: RowDropZone) -> LinePlace? {
        switch zone {
        case .above:
            return .pinned(spot.container, before: spot.lineID)
        case .below:
            if case .folder(let folder) = spot.kind, folder.isOpen { return store.library.placeAtHead(of: folder) }
            return store.library.place(after: spot.lineID, in: spot.container)
        case .into:
            return nil
        }
    }

    /// The folder a drop in the middle files into.
    private var intoFolder: UUID? {
        switch spot.kind {
        case .folder(let folder): folder.id
        case .empty: spot.lineID
        case .line: nil
        }
    }

    private func hover(at point: CGPoint) -> Bool {
        let next = zone(at: point)
        guard next != zone else { return !forbidden }
        zone = next
        let cargo = store.drag?.lineID
        // A folder can't go inside itself or anything inside it.
        let tree = store.drag.flatMap { drag -> Set<UUID>? in
            if case .folder(let id) = drag { store.library.folderTree(under: id) } else { nil }
        } ?? []
        if let place = place(for: next) {
            if case .pinned(let container, _) = place { forbidden = container.folderID.map(tree.contains) ?? false }
            shows = !forbidden && (cargo.map { store.library.canMoveLine($0, to: place) } ?? true)
        } else {
            forbidden = intoFolder.map(tree.contains) ?? true
            shows = !forbidden
        }
        return !forbidden
    }

    private func leave() {
        zone = nil
        shows = false
        forbidden = false
    }

    private func land(at point: CGPoint, url: URL?) {
        let landing = zone(at: point)
        withAnimation(Motion.spring(reduce: reduceMotion)) {
            if let place = place(for: landing) {
                store.drop(url, at: place)
            } else if let folderID = intoFolder {
                store.drop(url, inFolder: folderID)
            }
        }
    }
}

// MARK: Essentials

extension View {
    /// Makes an Essential a place to drop between icons: its leading half takes what's dropped in
    /// front of it, its trailing half behind it.
    func essentialDropTarget(_ tabID: UUID, gap: CGFloat) -> some View {
        modifier(EssentialDropTarget(tabID: tabID, gap: gap))
    }
}

private struct EssentialDropTarget: ViewModifier {
    let tabID: UUID
    /// The space between icons. The mark sits in the middle of it.
    let gap: CGFloat

    @Environment(BrowserStore.self) private var store
    @State private var leading: Bool?
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .overlay(alignment: leading == false ? .trailing : .leading) {
                if let leading {
                    InsertionMark(vertical: true)
                        .padding(.vertical, 4)
                        .offset(x: (leading ? -1 : 1) * (gap / 2 + 3.5))
                }
            }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onDrop(of: SpineDropDelegate.types, delegate: SpineDropDelegate(
                store: store,
                takes: { if case .tab = $0 { true } else { false } },
                over: { point in hover(at: point) },
                left: { withAnimation(.easeOut(duration: 0.12)) { leading = nil } },
                perform: { point, url in
                    withAnimation(.easeOut(duration: 0.2)) { store.drop(url, at: place(at: point)) }
                }
            ))
    }

    private func place(at point: CGPoint) -> LinePlace {
        point.x < width / 2 ? .essentials(before: tabID) : store.library.place(afterEssential: tabID)
    }

    private func hover(at point: CGPoint) -> Bool {
        let front = point.x < width / 2
        let changes = store.drag?.lineID.map { store.library.canMoveLine($0, to: place(at: point)) } ?? true
        let next: Bool? = changes ? front : nil
        if next != leading { withAnimation(.easeOut(duration: 0.12)) { leading = next } }
        return true
    }
}

// MARK: Without a drag

/// A line's place among its neighbours, for "Move up" and "Move down" without dragging.
struct LineMoves: Equatable {
    let lineID: UUID
    /// The container the line sits in. Nil for Essentials.
    let container: PinnedContainer?
    /// The lines of the container, or the Essentials, in order.
    let siblings: [UUID]

    private var index: Int? { siblings.firstIndex(of: lineID) }

    var up: LinePlace? {
        guard let index, index > 0 else { return nil }
        return place(before: siblings[index - 1])
    }

    var down: LinePlace? {
        guard let index, index < siblings.count - 1 else { return nil }
        return place(before: index + 2 < siblings.count ? siblings[index + 2] : nil)
    }

    private func place(before: UUID?) -> LinePlace {
        container.map { .pinned($0, before: before) } ?? .essentials(before: before)
    }
}

extension View {
    /// VoiceOver's "Move up" and "Move down" on a row.
    func lineMoveActions(_ moves: LineMoves?) -> some View {
        modifier(LineMoveActions(moves: moves))
    }
}

private struct LineMoveActions: ViewModifier {
    let moves: LineMoves?
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if let moves, let up = moves.up {
                Button("Move up") { move(moves.lineID, to: up) }
            }
            if let moves, let down = moves.down {
                Button("Move down") { move(moves.lineID, to: down) }
            }
        }
    }

    private func move(_ lineID: UUID, to place: LinePlace) {
        withAnimation(Motion.spring(reduce: reduceMotion)) { _ = store.moveLine(lineID, to: place) }
    }
}

/// "Move up" and "Move down" in a menu, within the line's container or among Essentials.
struct MoveLineButtons: View {
    let lineID: UUID
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let up = store.library.stepPlace(for: lineID, by: -1)
        let down = store.library.stepPlace(for: lineID, by: 1)
        Button("Move up", systemImage: "arrow.up") { move(to: up) }
            .disabled(up == nil)
        Button("Move down", systemImage: "arrow.down") { move(to: down) }
            .disabled(down == nil)
    }

    private func move(to place: LinePlace?) {
        guard let place else { return }
        withAnimation(Motion.spring(reduce: reduceMotion)) { _ = store.moveLine(lineID, to: place) }
    }
}

// MARK: A line of Pinned

/// One line of Pinned in the Sidebar, at the top or in an open folder: its row, where it takes
/// drops, and its moves for VoiceOver.
struct PinnedLineRow: View {
    let entry: SpineEntry
    let binding: SpaceBinding
    let container: PinnedContainer
    let siblings: [UUID]
    var depth = 0

    var body: some View {
        let moves = LineMoves(lineID: entry.id, container: container, siblings: siblings)
        switch entry {
        case .tab(let tab):
            TabRow(tab: tab, binding: binding)
                .lineMoveActions(moves)
                .lineDropTarget(LineDropSpot(lineID: tab.id, container: container))
        case .pair(let pair):
            PairRow(pair: pair, binding: binding, moves: moves)
                .lineDropTarget(LineDropSpot(lineID: pair.id, container: container))
        case .folder(let folder):
            FolderRow(folder: folder, binding: binding, depth: depth, container: container, siblings: siblings)
        }
    }
}

// MARK: Over a page

/// Covers a window's page while a folder or a Pair is in flight. Neither opens in a window, and the
/// page mustn't take the text they carry, so a drop here does nothing.
struct LineDragShield: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onDrop(of: SpineDropDelegate.types, delegate: RefusingDrop())
            .accessibilityHidden(true)
    }

    private struct RefusingDrop: DropDelegate {
        func validateDrop(info: DropInfo) -> Bool { true }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .forbidden) }
        func performDrop(info: DropInfo) -> Bool { false }
    }
}

extension DragCargo {
    /// A folder or a Pair: lines that only move within Pinned.
    var onlyMovesInPinned: Bool {
        switch self {
        case .folder, .pair: true
        case .tab, .web: false
        }
    }
}
