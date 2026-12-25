import SwiftUI

/// The Spine at full width (280pt unless dragged wider or narrower): space header and bindings, Essentials, Pinned, Today with its copper
/// countdown, and Search or command. The home for organizing.
struct SidebarView: View {
    var width: CGFloat = Metrics.sidebarWidth

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.spineTopInset) private var spineTopInset
    /// The software keyboard's top edge, and the foot of the list, while a folder or tab is being named.
    @State private var keyboardTop: CGFloat?
    @State private var listFoot: CGFloat = 0

    var body: some View {
        let space = store.activeSpace
        let binding = space.binding
        // A row named low in the list would sit under the keyboard, so the list makes room.
        let namingID = store.renamingFolderID ?? store.renamingTabID
        let covered = namingID == nil ? 0 : keyboardTop.map { max(0, listFoot - $0) } ?? 0
        VStack(alignment: .leading, spacing: SpineMetrics.sectionGap) {
            if store.isPrivate { PrivateHeader() } else { header(space) }
            if !store.isPrivate { essentials(binding) }
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: SpineMetrics.sectionGap) {
                        pinned(space)
                        today(space)
                    }
                    .padding(.bottom, covered)
                }
                .scrollIndicators(.hidden)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { listFoot = $0 }
                .onChange(of: covered) { _, covered in
                    guard covered > 0, let rowID = store.renamingFolderID ?? store.renamingTabID else { return }
                    withAnimation(Motion.spring(reduce: reduceMotion)) { scroller.scrollTo(rowID, anchor: .center) }
                }
            }
            .keyboardTop($keyboardTop)
            if let batch = store.library.lastShelved[space.id] {
                HStack {
                    Button {
                        store.isArchiveOpen = true
                    } label: {
                        Label("\(batch.items.count) shelved", systemImage: "archivebox")
                            .font(Typeface.countdown)
                            .foregroundStyle(binding.ink(p))
                            .frame(minHeight: Platform.isMac ? 28 : 44)
                    }
                    .accessibilityHint("Show the archive")
                    Spacer()
                    Button {
                        withAnimation(Motion.spring(reduce: reduceMotion)) {
                            store.library.undoShelving(in: space.id, batchID: batch.id)
                        }
                    } label: {
                        Text("Undo")
                            .font(Typeface.footnoteStrong)
                            .foregroundStyle(binding.ink(p))
                            .padding(.horizontal, 8)
                            .frame(minHeight: Platform.isMac ? 28 : 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Undo archiving tabs")
                }
                .buttonStyle(.plain)
                .padding(.leading, SpineMetrics.rowInset)
                .transition(.opacity)
            }
            DownloadsLine(binding: binding)
            commandField(binding)
        }
        .padding(.top, SpineMetrics.sidebarTop + spineTopInset)
        .padding(.leading, SpineMetrics.leading)
        .padding(.trailing, SpineMetrics.trailing)
        .padding(.bottom, SpineMetrics.bottom)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(
            LinearGradient(colors: [binding.tint(p), binding.deep(p)], startPoint: .top, endPoint: .bottom)
        )
    }

    // MARK: Header

    private func header(_ space: Space) -> some View {
        let target: CGFloat = Platform.isMac ? 28 : 44
        // Keep room for the name, even at the narrowest sidebar width.
        let available = width - SpineMetrics.leading - SpineMetrics.trailing - 8
        let slots = min(4, max(1, Int((available - 108) / target)))
        let limit = store.spaces.count > slots ? slots - 1 : slots
        let visible = store.spaces.prefix(limit)
        let hidden = store.spaces.count - visible.count
        return HStack(spacing: 0) {
            Menu {
                SpaceChoices(space: space)
            } label: {
                HStack(spacing: 5) {
                    Text(space.name).font(Typeface.spaceTitle).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(space.binding.ink(p))
                .frame(minHeight: target)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .pointerHelp("Switch or edit spaces")
            .accessibilityLabel("\(space.name), switch or edit spaces")
            Spacer(minLength: 4)
            ForEach(visible) { other in
                let index = store.spaces.firstIndex { $0.id == other.id } ?? 0
                Button {
                    withAnimation(Motion.spring(reduce: reduceMotion)) { store.switchSpace(to: other.id) }
                } label: {
                    SpaceDot(space: other, isActive: other.id == space.id, ground: space.binding.tint(p),
                             activeSize: SpineMetrics.spaceDot)
                        .frame(width: target, height: target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerLift()
                .pointerHelp("\(other.name) (⌃\(index + 1))")
                .accessibilityLabel("\(other.name) space")
                .accessibilityAddTraits(other.id == space.id ? .isSelected : [])
                .contextMenu { SpaceMenu(space: other) }
            }
            if hidden > 0 {
                Menu {
                    SpaceChoices(space: space)
                } label: {
                    Text("+\(hidden)").font(Typeface.footnoteStrong)
                        .foregroundStyle(space.binding.ink(p))
                        .frame(width: target, height: target)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .pointerHelp("Show all spaces")
                .accessibilityLabel("\(hidden) more spaces")
            }
        }
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .simultaneousGesture(spaceSwipe)
        .contextMenu { SpaceMenu(space: space) }
    }

    /// Horizontal swipe on the header or Essentials switches spaces.
    private var spaceSwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                withAnimation(Motion.spring(reduce: reduceMotion)) {
                    store.stepSpace(by: value.translation.width < 0 ? 1 : -1)
                }
            }
    }

    // MARK: Essentials

    private func essentials(_ binding: SpaceBinding) -> some View {
        let gap = SpineMetrics.essentialGap
        let radius = SpineMetrics.essentialRadius
        let columns = Array(repeating: GridItem(.flexible(), spacing: gap), count: 4)
        return LazyVGrid(columns: columns, spacing: gap) {
            ForEach(store.essentials) { tab in
                let isShown = store.paneIndex(showing: tab.id) != nil
                Button {
                    store.select(tab.id)
                } label: {
                    FaviconView(tab: tab, size: 22)
                        .frame(maxWidth: .infinity)
                        .frame(height: SpineMetrics.essentialHeight)
                        .background(p.raised, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .overlay {
                            if isShown {
                                RoundedRectangle(cornerRadius: radius, style: .continuous)
                                    .strokeBorder(binding.ink(p), lineWidth: 1.5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .pointerLift()
                .overlay { TabSoundBadge(tab: tab, binding: binding, ground: p.raised) }
                .pointerHelp(tab.displayTitle)
                .accessibilityLabel(tab.accessibleName)
                .tabDragSource(tab)
                .contextMenu { TabMenu(tab: tab) }
                .lineMoveActions(LineMoves(lineID: tab.id, container: nil, siblings: store.essentials.map(\.id)))
                .essentialDropTarget(tab.id, gap: gap)
            }
        }
        .keepDropTarget(.essential, radius: 18)
        .gesture(spaceSwipe)
    }

    // MARK: Pinned and Today

    @ViewBuilder
    private func pinned(_ space: Space) -> some View {
        let entries = store.spineEntries(in: space.id).pinned
        if !store.isPrivate, !entries.isEmpty || store.drag != nil {
            VStack(alignment: .leading, spacing: 2) {
                SectionLabel(text: "Pinned", color: space.binding.secondary(p))
                    .padding(.horizontal, SpineMetrics.rowInset)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("New folder", systemImage: "folder.badge.plus") {
                            withAnimation(Motion.spring(reduce: reduceMotion)) { store.newFolder() }
                        }
                    }
                if entries.isEmpty { PinPlaceholder() }
                let container = PinnedContainer(spaceID: space.id, folderID: nil)
                let siblings = entries.map(\.id)
                ForEach(entries) { entry in
                    PinnedLineRow(entry: entry, binding: space.binding, container: container, siblings: siblings)
                        .transition(.spineRow(shelving: store.isShelving(entry), reduceMotion: reduceMotion))
                }
            }
            .keepDropTarget(.pinned, radius: 12)
        }
    }

    private func today(_ space: Space) -> some View {
        let entries = store.spineEntries(in: space.id).today
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                SectionLabel(text: store.isPrivate ? PrivateRules.listLabel : "Today", color: space.binding.secondary(p))
                Spacer()
                if !store.isPrivate { ArchiveCountdown(spaceID: space.id) }
            }
            .padding(.leading, SpineMetrics.rowInset)
            .padding(.trailing, 6)
            .padding(.bottom, 6)
            .frame(minHeight: 28)

            if entries.isEmpty {
                Text(store.isPrivate ? "Nothing open." : "Nothing open today.")
                    .font(Typeface.footnote)
                    .foregroundStyle(space.binding.secondary(p))
                    .padding(.horizontal, SpineMetrics.rowInset)
                    .padding(.vertical, SpineMetrics.rowVertical)
            }
            ForEach(entries) { row($0, binding: space.binding) }
        }
    }

    @ViewBuilder
    private func row(_ entry: SpineEntry, binding: SpaceBinding) -> some View {
        Group {
            switch entry {
            case .tab(let tab): TabRow(tab: tab, binding: binding)
            case .pair(let pair): PairRow(pair: pair, binding: binding)
            case .folder(let folder):
                FolderRow(folder: folder, binding: binding,
                          container: PinnedContainer(spaceID: folder.spaceID, folderID: nil), siblings: [])
            }
        }
        .transition(.spineRow(shelving: store.isShelving(entry), reduceMotion: reduceMotion))
    }

    // MARK: Command

    private func commandField(_ binding: SpaceBinding) -> some View {
        Button {
            store.isSidebarOverlayOpen = false
            store.isCommandBarOpen = true
        } label: {
            let label = HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: Platform.isMac ? 12 : 13, weight: .bold))
                    .foregroundStyle(binding.ink(p))
                Text("Search or command")
                    .font(Platform.isMac ? Typeface.footnote : Typeface.row)
                    .foregroundStyle(Platform.isMac ? binding.secondary(p) : p.textSecondary)
                Spacer(minLength: 0)
            }
            if Platform.isMac {
                // A quiet field on the cloth, the height of a row.
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                label
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(p.raised.opacity(0.55), in: shape)
                    .overlay { shape.strokeBorder(binding.secondary(p).opacity(0.16), lineWidth: 1) }
                    .contentShape(shape)
            } else {
                label
                    .padding(.vertical, 11)
                    .padding(.horizontal, 14)
                    .background(p.raised, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .pointerLift()
        .pointerHelp("Search or command (⌘L)")
    }
}

/// The name and the compact strip expose the same destinations and actions.
struct SpaceChoices: View {
    let space: Space
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ForEach(Array(store.spaces.enumerated()), id: \.element.id) { index, other in
            Button {
                withAnimation(Motion.spring(reduce: reduceMotion)) { store.switchSpace(to: other.id) }
            } label: {
                let title = "\(other.emoji) \(other.name)   ⌃\(index + 1)"
                if other.id == space.id {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }
        }
        Divider()
        SpaceMenu(space: space)
    }
}

/// Long-press a space: name it, bind it, or start another.
struct SpaceMenu: View {
    let space: Space
    @Environment(BrowserStore.self) private var store

    var body: some View {
        Button("Edit \(space.name)…", systemImage: "paintpalette") { store.editSpace(space.id) }
        if store.spaces.count < Library.maximumSpaces {
            Button("New space", systemImage: "plus.square.on.square") { store.newSpace() }
        }
    }
}

/// A space's binding as a dot. The active one wears a ring; color is never the only cue,
/// so the label carries the name.
struct SpaceDot: View {
    let space: Space
    let isActive: Bool
    let ground: Color
    var activeSize: CGFloat = 16
    @Environment(\.palette) private var p

    var body: some View {
        let ink = space.binding.ink(p)
        Circle()
            .fill(ink)
            .frame(width: isActive ? activeSize : activeSize - 2, height: isActive ? activeSize : activeSize - 2)
            .padding(isActive ? 3.5 : 0)
            .background {
                if isActive {
                    Circle().fill(ground)
                    Circle().strokeBorder(ink, lineWidth: 1.5)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Copper counts down. The time until the next unpinned tab archives sits on the Today label,
/// never on a tab.
struct ArchiveCountdown: View {
    let spaceID: UUID
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let next = store.library.nextArchive(in: spaceID) {
                let remaining = max(0, next.date.timeIntervalSince(context.date))
                Button {
                    store.isArchiveOpen = true
                } label: {
                    Label(Self.format(remaining), systemImage: "archivebox")
                        .labelStyle(.titleAndIcon)
                        .font(Typeface.countdown)
                        .foregroundStyle(p.time)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 8)
                        .background(p.timeSoft, in: Capsule())
                        .frame(minHeight: Platform.isMac ? 28 : 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerHelp("\(next.tab.displayTitle) · \(Self.shelvesAt(next.date)). Show archive")
                .accessibilityLabel("Show archive. \(next.tab.displayTitle) archives in \(Self.spoken(remaining))")
            }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int(ceil(seconds / 60)))
        let h = minutes / 60
        let m = minutes % 60
        return h > 0 ? String(format: "%dh %02dm", h, m) : "\(m)m"
    }

    /// The clock time behind the countdown, for the pointer.
    static func shelvesAt(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return "The next tab shelves at \(time)" }
        if Calendar.current.isDateInTomorrow(date) { return "The next tab shelves tomorrow at \(time)" }
        return "The next tab shelves \(date.formatted(.dateTime.weekday(.wide))) at \(time)"
    }

    static func spoken(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int(ceil(seconds / 60)))
        let hours = minutes / 60
        let rest = minutes % 60
        let hourText = hours == 1 ? "1 hour" : "\(hours) hours"
        let minuteText = rest == 1 ? "1 minute" : "\(rest) minutes"
        if hours == 0 { return minuteText }
        return rest == 0 ? hourText : "\(hourText) \(minuteText)"
    }
}

/// Shared by the selected tab and the Pair that contains it.
struct SpineRowPaper: View {
    let binding: SpaceBinding
    var isFocused = true
    @Environment(\.palette) private var p

    var body: some View {
        RoundedRectangle(cornerRadius: SpineMetrics.rowRadius, style: .continuous)
            .fill(p.raised)
            .opacity(isFocused ? 1 : 0.6)
            .shadow(color: p.text.opacity(p.isDark ? 0 : 0.08), radius: 1, y: 1)
            .shadow(color: binding.ink(p).opacity(p.isDark ? 0 : 0.10), radius: 6, y: 4)
    }
}

/// A Pinned or Today row: favicon and title, 15/20. The row on screen sits on paper.
struct TabRow: View {
    let tab: BrowserTab
    let binding: SpaceBinding

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swipe: CGFloat = 0
    /// Under the Mac's pointer the row offers its ×.
    @State private var hovering = false

    var body: some View {
        let showsClose = Platform.isMac && hovering
        let shownIn = store.paneIndex(showing: tab.id)
        let isActive = shownIn != nil
        let isFocused = shownIn == store.focusedPaneIndex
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
                    // The title gives way to the ×, so the two never overlap.
                    .padding(.trailing, showsClose ? 20 : 0)
            }
            TabSoundRoom(tab: tab)
        }
        .padding(.vertical, SpineMetrics.rowVertical)
        .padding(.horizontal, SpineMetrics.rowInset)
        .background {
            if isActive {
                SpineRowPaper(binding: binding, isFocused: isFocused)
            }
        }
        .overlay(alignment: .leading) {
            if isActive { ActiveMark(binding: binding, isFocused: isFocused).padding(.leading, 3) }
        }
        .contentShape(RoundedRectangle(cornerRadius: SpineMetrics.rowRadius, style: .continuous))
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
                .pointerLift()
            }
        }
        .overlay(alignment: .trailing) {
            if showsClose, !isRenaming {
                Button {
                    withAnimation(Motion.spring(reduce: reduceMotion)) { store.close(tab.id) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(binding.secondary(p))
                        .frame(width: 22, height: 22)
                        .background(binding.ink(p).opacity(0.1), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 7)
                .transition(.opacity)
                .pointerHelp(tab.isBookmarklet ? "Remove bookmarklet" : "Close tab (⌘W)")
                .accessibilityLabel("\(tab.isBookmarklet ? "Remove" : "Close") \(tab.displayTitle)")
            }
        }
        .overlay(alignment: .trailing) {
            if !isRenaming {
                TabSoundButton(tab: tab, binding: binding)
                    .padding(.trailing, SoundMetrics.rowTrailing(besideClose: showsClose))
            }
        }
        .onHover { over in
            withAnimation(.easeOut(duration: 0.12)) { hovering = over }
        }
        .offset(x: swipe)
        .opacity(1 - min(0.6, Double(-swipe) / 200))
        .simultaneousGesture(closeSwipe, including: isRenaming ? .subviews : .all)
        .tabDragSource(tab)
        .contextMenu { TabMenu(tab: tab) }
        .accessibilityLabel(tab.accessibleName)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityAction(named: tab.isBookmarklet ? "Remove" : "Close") { store.close(tab.id) }
    }

    /// Swipe a row left to close it.
    private var closeSwipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                swipe = min(0, value.translation.width)
            }
            .onEnded { value in
                let horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.5
                if horizontal, value.translation.width < -90 {
                    withAnimation(Motion.spring(reduce: reduceMotion)) { store.close(tab.id) }
                } else {
                    withAnimation(Motion.spring(reduce: reduceMotion)) { swipe = 0 }
                }
            }
    }
}

/// Long-press a tab: pin, name, move, pair, close.
struct TabMenu: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store

    var body: some View {
        if tab.isBookmarklet {
            BookmarkletMenu(tab: tab)
        } else if store.isPrivate {
            PrivateTabMenu(tab: tab)
        } else {
            pageItems
        }
    }

    @ViewBuilder
    private var pageItems: some View {
        switch tab.tier {
        case .today:
            Button("Pin to \(store.activeSpace.name)", systemImage: "pin") { store.setTier(.pinned, for: tab.id) }
            Button("Move to Essentials", systemImage: "square.grid.2x2") { store.setTier(.essential, for: tab.id) }
        case .pinned:
            Button("Unpin", systemImage: "pin.slash") { store.setTier(.today, for: tab.id) }
            Button("Move to Essentials", systemImage: "square.grid.2x2") { store.setTier(.essential, for: tab.id) }
        case .essential:
            Button("Move to Pinned in \(store.activeSpace.name)", systemImage: "pin") {
                store.setTier(.pinned, for: tab.id)
            }
        }

        if store.canRename(tab) {
            Button("Rename", systemImage: "pencil") { store.beginRenamingTab(tab.id) }
            if tab.customTitle != nil {
                Button("Use the page’s title", systemImage: "arrow.uturn.backward") {
                    store.library.setCustomTitle(nil, for: tab.id)
                }
            }
        }
        if tab.tier != .today { MoveLineButtons(lineID: tab.id) }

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
        TabLinkItems(tab: tab)
        if store.isPair {
            Button("Open on the left", systemImage: "rectangle.lefthalf.inset.filled") { store.place(tab.id, inPane: 0) }
            Button("Open on the right", systemImage: "rectangle.righthalf.inset.filled") { store.place(tab.id, inPane: 1) }
        } else if store.focusedPane.tabID != tab.id {
            Button("Pair with current tab", systemImage: "rectangle.split.2x1") { store.openPair(with: tab.id) }
        }

        Divider()
        TabMediaMenu(tab: tab)

        Divider()
        TabArchiveItems(tab: tab)
        Button("Close tab", systemImage: "xmark", role: .destructive) { store.close(tab.id) }
    }
}
