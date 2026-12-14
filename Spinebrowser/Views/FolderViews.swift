import SwiftUI

// MARK: The mark

/// A folder, drawn in the space's binding. Closed, it's cloth with an ink edge. Open, the front
/// leans forward and fills with ink.
struct FolderMark: View {
    var isOpen = false
    let binding: SpaceBinding
    /// The mark's width. It keeps the 24 by 22 box it was drawn in.
    var size: CGFloat = 22
    /// Bumps when a tab lands in the folder. The mark nods once.
    var arrivals = 0

    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ink = binding.ink(p)
        let cloth = binding.tint(p)
        let line = StrokeStyle(lineWidth: size / 24 * 1.6, lineCap: .round, lineJoin: .round)
        let lean: CGFloat = isOpen ? 1 : 0
        ZStack {
            FolderBack().fill(cloth)
            FolderBack().fill(ink).opacity(isOpen ? 0.32 : 0)
            FolderBack().stroke(ink, style: line)
            FolderFront(lean: lean).fill(cloth)
            FolderFront(lean: lean).fill(ink).opacity(lean)
            FolderFront(lean: lean).stroke(ink, style: line)
        }
        .frame(width: size, height: size * 22 / 24)
        .animation(Motion.spring(reduce: reduceMotion), value: isOpen)
        .keyframeAnimator(initialValue: 1.0, trigger: arrivals) { mark, scale in
            mark.scaleEffect(reduceMotion ? 1 : scale)
        } keyframes: { _ in
            CubicKeyframe(1.18, duration: 0.14)
            CubicKeyframe(1.0, duration: 0.3)
        }
        .accessibilityHidden(true)
    }
}

/// The back of the folder, with its tab. Drawn in a 24 by 22 box.
private struct FolderBack: Shape {
    func path(in rect: CGRect) -> Path {
        let u = rect.width / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * u, y: rect.minY + y * u) }
        var path = Path()
        path.move(to: point(2.5, 11))
        path.addArc(tangent1End: point(2.5, 3.5), tangent2End: point(9.1, 3.5), radius: 2 * u)
        path.addLine(to: point(9.1, 3.5))
        path.addLine(to: point(11.3, 5.9))
        path.addArc(tangent1End: point(21.5, 5.9), tangent2End: point(21.5, 19.1), radius: 2 * u)
        path.addArc(tangent1End: point(21.5, 19.1), tangent2End: point(2.5, 19.1), radius: 2 * u)
        path.addArc(tangent1End: point(2.5, 19.1), tangent2End: point(2.5, 3.5), radius: 2 * u)
        path.closeSubpath()
        return path
    }
}

/// The front of the folder. As it opens, its top edge drops and leans away from the back.
private struct FolderFront: Shape {
    /// 0 closed, 1 open.
    var lean: CGFloat

    var animatableData: CGFloat {
        get { lean }
        set { lean = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let u = rect.width / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * u, y: rect.minY + y * u) }
        let top = 9 + 2.2 * lean
        let shift = 2 * lean
        var path = Path()
        path.move(to: point(12 + shift, top))
        path.addArc(tangent1End: point(21.5 + shift, top), tangent2End: point(21.5, 19.1), radius: 1.2 * u * lean)
        path.addArc(tangent1End: point(21.5, 19.1), tangent2End: point(2.5, 19.1), radius: 2 * u)
        path.addArc(tangent1End: point(2.5, 19.1), tangent2End: point(2.5 + shift, top), radius: 2 * u)
        path.addArc(tangent1End: point(2.5 + shift, top), tangent2End: point(21.5 + shift, top), radius: 1.2 * u * lean)
        path.closeSubpath()
        return path
    }
}

/// The page on screen, as a small icon on the corner of the folder that holds it.
private struct HeldTabBadge: View {
    let tab: BrowserTab
    let ground: Color

    var body: some View {
        FaviconView(tab: tab, size: 11)
            .padding(1.5)
            .background(ground, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            .offset(x: 5, y: 4)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
    }
}

// MARK: Where the folders are

/// Each folder in the strip reports where it sits, so its card can grow out of it.
struct FolderAnchorKey: PreferenceKey {
    static var defaultValue: [UUID: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension TabFolder {
    /// "12 tabs", "1 tab" or "Empty".
    static func countLabel(_ count: Int) -> String {
        switch count {
        case 0: "Empty"
        case 1: "1 tab"
        default: "\(count) tabs"
        }
    }
}

// MARK: The strip

/// A folder in the Spines or the Rail: one item. Tap it and its card comes out beside the strip.
struct FolderStripItem: View {
    let folder: TabFolder
    let binding: SpaceBinding
    /// `.rail` or `.spines`.
    let mode: SpineState

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @State private var isTargeted = false
    @State private var springLoad: Task<Void, Never>?

    /// A tab held over a folder this long opens its card, so the tab can go a level down.
    static let springLoadDelay: Duration = .milliseconds(600)

    var body: some View {
        let isOut = store.openFolderID == folder.id
        let held = store.shownTab(in: folder.id)
        let isFocused = held.map { store.paneIndex(showing: $0.id) == store.focusedPaneIndex } ?? false
        let isRail = mode == .rail
        // Like a tab on screen, the folder holding it sits on paper and joins the page.
        let joins = held != nil && (isRail || !store.isPair)
        let width: CGFloat = joins ? 50 : 44
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 12, bottomLeadingRadius: 12,
            bottomTrailingRadius: joins ? 0 : 12, topTrailingRadius: joins ? 0 : 12,
            style: .continuous
        )
        Button {
            store.toggleFolderCard(folder.id)
        } label: {
            FolderStripLabel(folder: folder, binding: binding, mode: mode, isOpen: isOut, onPaper: held != nil, held: held)
                .frame(width: width, alignment: .leading)
                .background {
                    if held != nil {
                        shape.fill(p.page).opacity(isFocused ? 1 : 0.6)
                    } else if !isRail {
                        shape.fill(binding.tint(p))
                    }
                }
                .overlay(alignment: isRail ? .leading : .topLeading) {
                    if held != nil {
                        ActiveMark(binding: binding, isFocused: isFocused, height: isRail ? 20 : 24)
                            .padding(.leading, 3)
                            .padding(.top, isRail ? 0 : 11)
                    }
                }
                .frame(width: 50, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(folder.name), folder")
        .accessibilityValue("\(TabFolder.countLabel(store.tabs(in: folder).count)), \(isOut ? "open" : "closed")")
        .pointerLift()
        .pointerHelp(folder.name)
        .anchorPreference(key: FolderAnchorKey.self, value: .bounds) { [folder.id: $0] }
        .folderDropTarget(folder.id, radius: 12, isTargeted: $isTargeted)
        .onChange(of: isTargeted) { _, over in
            springLoad?.cancel()
            guard over, !isOut else { return }
            springLoad = Task {
                try? await Task.sleep(for: Self.springLoadDelay)
                guard !Task.isCancelled else { return }
                store.openFolderCard(folder.id)
            }
        }
        .contextMenu { FolderMenu(folder: folder) }
    }
}

/// What a folder shows in the strip: its mark in the Rail; mark, name and count down a spine.
/// The card's tab draws it again, on paper.
struct FolderStripLabel: View {
    let folder: TabFolder
    let binding: SpaceBinding
    let mode: SpineState
    var isOpen = false
    var onPaper = false
    /// The page on screen, when it's somewhere in this folder.
    var held: BrowserTab?

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    /// Shorter than a tab's title down its spine, to leave the foot for the count.
    private static let nameLength: CGFloat = 70

    var body: some View {
        let mark = FolderMark(isOpen: isOpen, binding: binding, arrivals: store.folderArrivals[folder.id] ?? 0)
            .overlay(alignment: .bottomTrailing) {
                if let held, !isOpen { HeldTabBadge(tab: held, ground: onPaper ? p.page : binding.deep(p)) }
            }
            .animation(.easeOut(duration: 0.18), value: held?.id)
        if mode == .rail {
            mark.frame(width: 44, height: 44)
        } else {
            VStack(spacing: 11) {
                mark
                Text(folder.name)
                    .font(Typeface.footnoteStrong)
                    .foregroundStyle(onPaper ? p.text : binding.ink(p))
                    .lineLimit(1)
                    .frame(width: Self.nameLength, height: 18, alignment: .leading)
                    .rotationEffect(.degrees(90))
                    .frame(width: 18, height: Self.nameLength)
                Spacer(minLength: 0)
                Text("\(store.tabs(in: folder).count)")
                    .font(Typeface.countdown)
                    .foregroundStyle(onPaper ? p.textSecondary : binding.secondary(p))
                    .contentTransition(.numericText())
            }
            .padding(.top, 13)
            .padding(.bottom, 11)
            .frame(width: 44, height: 150)
        }
    }
}

// MARK: The Sidebar

/// A folder in the Sidebar: one row that opens in place, with what it holds stepped in below it.
struct FolderRow: View {
    let folder: TabFolder
    let binding: SpaceBinding
    var depth = 0

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTargeted = false

    /// Each level steps in this far. Past the third, the Sidebar has no more room to give.
    static let step: CGFloat = 18
    static let deepest = 3

    var body: some View {
        let isRenaming = store.renamingFolderID == folder.id
        let held = folder.isOpen ? nil : store.shownTab(in: folder.id)
        let count = store.tabs(in: folder).count
        let line = HStack(spacing: 10) {
            FolderMark(isOpen: folder.isOpen, binding: binding, size: 20,
                       arrivals: store.folderArrivals[folder.id] ?? 0)
                .frame(width: 20, height: 20)
            if isRenaming {
                NameField(folder: folder, font: Typeface.row)
            } else {
                Text(folder.name)
                    .font(Typeface.row)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let held {
                FaviconView(tab: held, size: 14).transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            if !folder.isOpen, !isRenaming {
                Text(count == 0 ? "Empty" : "\(count)")
                    .font(Typeface.countdown)
                    .foregroundStyle(binding.secondary(p))
                    .contentTransition(.numericText())
                    .transition(.opacity)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(binding.secondary(p))
                .rotationEffect(.degrees(folder.isOpen ? 90 : 0))
                .frame(width: 12)
        }
        .padding(.vertical, SpineMetrics.rowVertical)
        .padding(.horizontal, SpineMetrics.rowInset)
        .overlay(alignment: .leading) {
            if held != nil { ActiveMark(binding: binding).padding(.leading, 3).transition(.opacity) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        VStack(alignment: .leading, spacing: 2) {
            Group {
                // A field can't sit inside a button, so the row steps out of its own while it's named.
                if isRenaming {
                    line
                } else {
                    Button {
                        withAnimation(Motion.spring(reduce: reduceMotion)) { store.setFolder(folder.id, open: !folder.isOpen) }
                    } label: {
                        line
                    }
                    .buttonStyle(.plain)
                    .pointerLift()
                    .accessibilityLabel("\(folder.name), folder")
                    .accessibilityValue("\(TabFolder.countLabel(count)), \(folder.isOpen ? "open" : "closed")")
                }
            }
            .folderDropTarget(folder.id, radius: 10, isTargeted: $isTargeted)
            .contextMenu { FolderMenu(folder: folder) }

            if folder.isOpen {
                FolderLines(folder: folder, binding: binding, depth: depth + 1)
                    .padding(.leading, depth < Self.deepest ? Self.step : 0)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: held?.id)
    }
}

/// What an open folder holds in the Sidebar: tabs, Pairs and more folders.
private struct FolderLines: View {
    let folder: TabFolder
    let binding: SpaceBinding
    let depth: Int

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let entries = store.entries(in: folder)
        VStack(alignment: .leading, spacing: 2) {
            if entries.isEmpty {
                Text("Empty. Drop a tab here.")
                    .font(Typeface.footnote)
                    .foregroundStyle(binding.secondary(p))
                    .padding(.horizontal, SpineMetrics.rowInset)
                    .padding(.vertical, SpineMetrics.rowVertical)
            }
            ForEach(entries) { entry in
                Group {
                    switch entry {
                    case .tab(let tab): TabRow(tab: tab, binding: binding)
                    case .pair(let pair): PairRow(pair: pair, binding: binding)
                    case .folder(let inner): FolderRow(folder: inner, binding: binding, depth: depth)
                    }
                }
                .transition(.spineRow(shelving: false, reduceMotion: reduceMotion))
            }
        }
    }
}

// MARK: Naming

/// A folder's or a tab's name, typed in place. Return keeps it, and so does tapping away. Escape
/// puts the old one back. A folder left with no name keeps the old one; a tab left with none goes
/// back to its page's title. The words live in the store while they're typed.
struct NameField: View {
    enum Subject: Equatable {
        case folder(UUID)
        case tab(UUID)
    }

    let subject: Subject
    let font: Font

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool

    init(folder: TabFolder, font: Font) {
        subject = .folder(folder.id)
        self.font = font
    }

    init(tab: BrowserTab, font: Font) {
        subject = .tab(tab.id)
        self.font = font
    }

    private var isFolder: Bool {
        if case .folder = subject { true } else { false }
    }

    private var isNaming: Bool {
        switch subject {
        case .folder(let id): store.renamingFolderID == id
        case .tab(let id): store.renamingTabID == id
        }
    }

    private func selectAll() {
        let name: String
        switch subject {
        case .folder: name = store.folderNameDraft
        case .tab: name = store.tabNameDraft
        }
        selection = TextSelection(range: name.startIndex..<name.endIndex)
    }

    private func end(keeping: Bool = true) {
        switch subject {
        case .folder: store.endRenaming(keeping: keeping)
        case .tab: store.endRenamingTab(keeping: keeping)
        }
    }

    var body: some View {
        @Bindable var store = store
        TextField(isFolder ? "Folder name" : "Tab name", text: isFolder ? $store.folderNameDraft : $store.tabNameDraft,
                  selection: $selection)
            .textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(p.text)
            .tint(p.accent)
            .focused($isFocused)
            .doneSubmitLabel()
            .onSubmit { end() }
            .onKeyPress(.escape) {
                end(keeping: false)
                return .handled
            }
            .onAppear { isFocused = true }
            .onChange(of: isFocused) { _, focused in
                if focused {
                    // The whole name is selected, so typing replaces it. iOS often drops a selection
                    // set as the keyboard comes up, so the field is asked again a beat later.
                    selectAll()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(150))
                        if isFocused, isNaming { Platform.selectAllInFocusedField() }
                    }
                } else if isNaming {
                    end()
                }
            }
            // The Sidebar slid away over the page: the field is offscreen, so what was typed is kept.
            .onChange(of: store.isSidebarOverlayOpen) { _, open in
                if !open, case .tab = subject, isNaming { end() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(isFolder ? "Folder name" : "Tab name")
    }
}

// MARK: Menus

/// Long-press a folder: name it, add to it, take it apart.
struct FolderMenu: View {
    let folder: TabFolder
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let spring = Motion.spring(reduce: reduceMotion)
        Button("Rename", systemImage: "pencil") { store.beginRenaming(folder.id) }
        Button("New folder inside", systemImage: "folder.badge.plus") {
            withAnimation(spring) { store.newFolder(in: folder.id) }
        }
        if store.library.parent(of: folder) != nil {
            Button("Move to the top of Pinned", systemImage: "arrow.up.to.line") {
                withAnimation(spring) { store.library.moveFolder(folder.id, into: nil) }
            }
        }
        Divider()
        // Its tabs stay: they move up a level.
        Button("Remove folder, keep its tabs", systemImage: "folder.badge.minus") {
            withAnimation(spring) { store.deleteFolder(folder.id) }
        }
    }
}

/// In a tab's menu: file it in a folder, start one around it, or take it back out.
struct TabFolderMenu: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let spring = Motion.spring(reduce: reduceMotion)
        let spaceID = tab.spaceID ?? store.activeSpace.id
        let folders = store.library.folderList(in: spaceID)
        let home = store.library.home(of: tab)
        if folders.isEmpty {
            Button("New folder with this tab", systemImage: "folder.badge.plus") {
                withAnimation(spring) { store.newFolder(holding: tab.id) }
            }
        } else {
            Menu("Move to folder", systemImage: "folder") {
                ForEach(folders, id: \.folder.id) { item in
                    Button(String(repeating: "    ", count: item.depth) + item.folder.name) {
                        withAnimation(spring) { store.file(tab.id, in: item.folder.id) }
                    }
                    .disabled(item.folder.id == home)
                }
                Divider()
                Button("New folder", systemImage: "folder.badge.plus") {
                    withAnimation(spring) { store.newFolder(holding: tab.id) }
                }
            }
        }
        if let home, let folder = store.folder(id: home) {
            Button("Move out of \(folder.name)", systemImage: "arrow.up.to.line") {
                withAnimation(spring) { store.file(tab.id, in: nil) }
            }
        }
    }
}

// MARK: Filing by drop

extension View {
    /// Makes a folder a place to drop links and tabs. Under the finger it wears the accent's dashed edge.
    func folderDropTarget(_ folderID: UUID, radius: CGFloat, isTargeted: Binding<Bool>) -> some View {
        modifier(FolderDropTarget(folderID: folderID, radius: radius, isTargeted: isTargeted))
    }
}

private struct FolderDropTarget: ViewModifier {
    let folderID: UUID
    let radius: CGFloat
    @Binding var isTargeted: Bool

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .overlay {
                if isTargeted {
                    shape
                        .fill(p.accentSoft.opacity(0.55))
                        .overlay { shape.strokeBorder(p.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                withAnimation(Motion.spring(reduce: reduceMotion)) { store.drop(urls.first, inFolder: folderID) }
                return true
            } isTargeted: { isTargeted = $0 }
            .animation(.easeOut(duration: 0.15), value: isTargeted)
            .sensoryFeedback(.impact(weight: .light), trigger: store.folderArrivals[folderID] ?? 0)
    }
}
