import Foundation
import os

// MARK: Reordering Pinned and Essentials
//
// Order is never stored as a number. It falls out of the arrays, and `Library.pinnedEntries` is the
// one place that reads it:
//  - Tabs list in the order they have in `Library.tabs`. A Pinned tab's container is its `folderID`.
//  - A folder sits just above the tab line it's anchored to (`beforeTabID`), or after every tab line
//    beside it when that's nil. Folders that share an anchor keep the order they have in `folders`.
//  - A Pair is one line, standing at whichever of its tabs comes first in `tabs`.
//
// A move works on lines, the way the Spine shows them: a tab, a Pair (its tabs travel together) or a
// folder. `Reorder` is handed every container of the Spaces involved, read as lines through
// `pinnedEntries`. It takes the moving line out, puts it in at its place, and writes the arrays back
// so `pinnedEntries` reads exactly those lines. It reads nothing else and changes nothing else.
//
// Invariants after a move:
//  1. Only the moving tabs change place in `tabs`. Every other tab keeps its order against the rest,
//     so Today, Essentials and the containers the move doesn't touch stay as they were.
//  2. In each container, the tab each line stands at comes in `tabs` in the order the lines show.
//  3. Every listed folder's `parentID` is its container, and its `beforeTabID` is the tab the next
//     tab line below it stands at, or nil when no tab line follows it.
//  4. In `folders`, each container's folders refill the slots they held between them, in the order
//     they show. Folders of other containers and of other Spaces keep their slots.
//  5. A folder never goes inside itself or any folder inside it, and never changes Space.
//  6. Every tab of a line that lands in Pinned is Pinned, in the place's Space, filed in its container.
//     A line that lands in Essentials is one tab: Essential, in no Space and no folder.
//  7. A move that changes nothing returns nil, so nothing saves.

/// A container in a Space's Pinned: its top level, or a folder.
struct PinnedContainer: Hashable {
    var spaceID: UUID
    /// Nil for the top of Pinned.
    var folderID: UUID?
}

/// One line of a container, as a move sees it.
enum PinnedLine: Equatable {
    case tab(UUID)
    /// A Pair, with its tabs in the order they stand in `tabs`: the first is the one it stands at.
    case pair(UUID, tabs: [UUID])
    case folder(UUID)

    var id: UUID {
        switch self {
        case .tab(let id), .pair(let id, _), .folder(let id): id
        }
    }

    var tabIDs: [UUID] {
        switch self {
        case .tab(let id): [id]
        case .pair(_, let tabs): tabs
        case .folder: []
        }
    }

    /// The tab this line stands at in `tabs`. Nil for a folder.
    var anchor: UUID? { tabIDs.first }
}

/// Where a moving line goes.
enum LinePlace: Equatable {
    /// Into a container of a Space's Pinned: just above the line `before`, or at its foot when nil.
    case pinned(PinnedContainer, before: UUID?)
    /// Among Essentials: just before the Essential `before`, or after the last.
    case essentials(before: UUID?)
}

/// The pure part of a move: arrays in, arrays out.
struct Reorder {
    var tabs: [BrowserTab]
    var folders: [TabFolder]
    /// Every container of the Spaces involved, with its lines as `pinnedEntries` lists them now.
    var lines: [PinnedContainer: [PinnedLine]]

    typealias Result = (tabs: [BrowserTab], folders: [TabFolder], lines: [PinnedContainer: [PinnedLine]])

    /// The arrays after moving `line` to `place`, and the lines they now read as.
    /// Nil when the move isn't allowed or changes nothing.
    func moving(_ line: PinnedLine, to place: LinePlace, now: Date = .now) -> Result? {
        switch place {
        case .pinned(let container, let before):
            movingToPinned(line, container: container, before: before, now: now)
        case .essentials(let before):
            movingToEssentials(line, before: before, now: now)
        }
    }

    // MARK: Into Pinned

    private func movingToPinned(_ line: PinnedLine, container to: PinnedContainer, before: UUID?, now: Date) -> Result? {
        guard lines[to] != nil else { return nil }
        if case .folder(let folderID) = line {
            guard let folder = folders.first(where: { $0.id == folderID }), folder.spaceID == to.spaceID else { return nil }
            if let target = to.folderID, tree(under: folderID).contains(target) { return nil }
        }
        if case .tab(let tabID) = line, tabs.first(where: { $0.id == tabID }) == nil { return nil }

        var lines = self.lines
        let from = lines.first { $0.value.contains { $0.id == line.id } }?.key
        let oldIndex = from.flatMap { key in lines[key]?.firstIndex { $0.id == line.id } }
        for key in lines.keys { lines[key]?.removeAll { $0.id == line.id } }

        var dest = lines[to] ?? []
        let at: Int
        if let before, before != line.id {
            guard let index = dest.firstIndex(where: { $0.id == before }) else { return nil }
            at = index
        } else if before == line.id {
            // Dropped on itself: it stays where it was.
            guard from == to, let oldIndex else { return nil }
            at = oldIndex
        } else {
            at = dest.count
        }
        dest.insert(line, at: at)
        lines[to] = dest

        var tabs = self.tabs
        let moving = line.tabIDs
        if !moving.isEmpty {
            let originalFirst = tabs.firstIndex { moving.contains($0.id) }
            var group = moving.compactMap { id in tabs.first { $0.id == id } }
            let stays = group.allSatisfy { $0.tier == .pinned && $0.spaceID == to.spaceID }
            // Where the group sat, counted in `tabs` without it.
            let resting = originalFirst.map { first in tabs[..<first].filter { !moving.contains($0.id) }.count }
            tabs.removeAll { moving.contains($0.id) }
            for i in group.indices {
                if group[i].tier != .pinned {
                    group[i].tier = .pinned
                    group[i].lastActiveAt = now
                }
                group[i].spaceID = to.spaceID
                group[i].folderID = to.folderID
            }
            // The group goes after the tab each line above it stands at, and before the next one's.
            let above = dest[..<at].compactMap(\.anchor)
            let below = dest[(at + 1)...].lazy.compactMap(\.anchor).first
            let lower = tabs.lastIndex { above.contains($0.id) }.map { $0 + 1 } ?? 0
            let upper = below.flatMap { id in tabs.firstIndex { $0.id == id } } ?? tabs.count
            let index: Int
            if stays, let resting {
                index = min(max(resting, lower), upper)
            } else if below != nil {
                index = upper
            } else if !above.isEmpty {
                index = lower
            } else {
                index = Self.pinnedFoot(in: tabs, spaceID: to.spaceID)
            }
            tabs.insert(contentsOf: group, at: index)
        }

        var folders = self.folders
        if case .folder(let folderID) = line, let i = folders.firstIndex(where: { $0.id == folderID }) {
            folders[i].parentID = to.folderID
        }
        return finish(tabs: tabs, folders: folders, lines: lines)
    }

    // MARK: Into Essentials

    private func movingToEssentials(_ line: PinnedLine, before: UUID?, now: Date) -> Result? {
        // Essentials hold tabs, one to a place.
        guard case .tab(let tabID) = line, let tab = tabs.first(where: { $0.id == tabID }) else { return nil }
        var lines = self.lines
        for key in lines.keys {
            lines[key] = lines[key]?.compactMap { entry in
                switch entry {
                case .tab(let id): return id == tabID ? nil : entry
                case .pair(let id, let members):
                    let rest = members.filter { $0 != tabID }
                    return rest.isEmpty ? nil : .pair(id, tabs: rest)
                case .folder: return entry
                }
            }
        }

        var tabs = self.tabs
        let original = tabs.firstIndex { $0.id == tabID }
        tabs.removeAll { $0.id == tabID }
        let essentials = tabs.filter { $0.tier == .essential }.map(\.id)
        var moved = tab
        if moved.tier != .essential {
            moved.tier = .essential
            moved.lastActiveAt = now
        }
        moved.spaceID = nil
        moved.folderID = nil

        let index: Int
        if let before, before != tabID {
            guard let k = essentials.firstIndex(of: before), let upper = tabs.firstIndex(where: { $0.id == before }) else { return nil }
            let lower = k > 0 ? (tabs.firstIndex { $0.id == essentials[k - 1] }).map { $0 + 1 } ?? 0 : 0
            index = tab.tier == .essential ? min(max(original ?? upper, lower), upper) : upper
        } else if before == tabID {
            guard tab.tier == .essential, let original else { return nil }
            index = original
        } else {
            let lower = (tabs.lastIndex { $0.tier == .essential }).map { $0 + 1 } ?? 0
            index = tab.tier == .essential ? max(original ?? lower, lower) : lower
        }
        tabs.insert(moved, at: min(index, tabs.count))
        return finish(tabs: tabs, folders: folders, lines: lines)
    }

    // MARK: Writing the lines back

    /// Writes each container's lines into its folders (invariants 3 and 4) and its tabs' folders,
    /// then reports no change if nothing did.
    private func finish(tabs: [BrowserTab], folders: [TabFolder], lines: [PinnedContainer: [PinnedLine]]) -> Result? {
        var tabs = tabs
        var folders = folders
        let tabIndex = Dictionary(tabs.indices.map { (tabs[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
        for (container, list) in lines {
            var next: UUID?
            for entry in list.reversed() {
                if let anchor = entry.anchor {
                    next = anchor
                    for id in entry.tabIDs {
                        if let i = tabIndex[id], tabs[i].tier == .pinned { tabs[i].folderID = container.folderID }
                    }
                } else if case .folder(let id) = entry, let i = folders.firstIndex(where: { $0.id == id }) {
                    folders[i].parentID = container.folderID
                    folders[i].beforeTabID = next
                }
            }
            let ids = list.compactMap { entry -> UUID? in
                if case .folder(let id) = entry { id } else { nil }
            }
            let slots = ids.compactMap { id in folders.firstIndex { $0.id == id } }.sorted()
            let ordered = ids.compactMap { id in folders.first { $0.id == id } }
            for (slot, folder) in zip(slots, ordered) { folders[slot] = folder }
        }
        guard tabs != self.tabs || folders != self.folders else { return nil }
        return (tabs, folders, lines)
    }

    /// A folder and every folder inside it, read from the lines.
    func tree(under folderID: UUID) -> Set<UUID> {
        var tree: Set<UUID> = [folderID]
        var queue = [folderID]
        while let next = queue.popLast() {
            for (container, list) in lines where container.folderID == next {
                for case .folder(let inner) in list where !tree.contains(inner) {
                    tree.insert(inner)
                    queue.append(inner)
                }
            }
        }
        return tree
    }

    /// Where a tab new to a Space's Pinned goes in `tabs` when nothing beside it says otherwise:
    /// after the Space's last Pinned tab, the last Pinned tab, or the last Essential.
    static func pinnedFoot(in tabs: [BrowserTab], spaceID: UUID) -> Int {
        if let last = tabs.lastIndex(where: { $0.tier == .pinned && $0.spaceID == spaceID }) { return last + 1 }
        if let last = tabs.lastIndex(where: { $0.tier == .pinned }) { return last + 1 }
        if let last = tabs.lastIndex(where: { $0.tier == .essential }) { return last + 1 }
        return 0
    }
}

// MARK: Reading the Library as lines

extension Library {
    /// A container's lines, as `pinnedEntries` lists them. A Pair lists the tabs of it the Spine can
    /// stand it at, in `tabs` order.
    func pinnedLines(in spaceID: UUID, folder folderID: UUID?) -> [PinnedLine] {
        pinnedEntries(in: spaceID, folder: folderID).map { entry in
            switch entry {
            case .tab(let tab): .tab(tab.id)
            case .pair(let pair): .pair(pair.id, tabs: orderedMembers(of: pair) { $0.tier != .essential && $0.spaceID == spaceID })
            case .folder(let folder): .folder(folder.id)
            }
        }
    }

    /// The line a drag or a menu means by an id, ready to move. A tab in a Pair means its Pair,
    /// unless it's going to Essentials, which take one tab.
    func reorder(for lineID: UUID, to place: LinePlace) -> (reorder: Reorder, line: PinnedLine)? {
        let toEssentials = if case .essentials = place { true } else { false }
        var spaceIDs: Set<UUID> = []
        let line: PinnedLine
        if let folder = folder(id: lineID) {
            line = .folder(folder.id)
            spaceIDs.insert(folder.spaceID)
        } else if let pair = pair(id: lineID) ?? (toEssentials ? nil : pair(containing: lineID)) {
            guard !toEssentials else { return nil }
            line = .pair(pair.id, tabs: orderedMembers(of: pair) { _ in true })
            spaceIDs.formUnion(pair.tabIDs.compactMap { tab(id: $0)?.spaceID })
        } else if let tab = tab(id: lineID) {
            line = .tab(tab.id)
            if let spaceID = tab.spaceID { spaceIDs.insert(spaceID) }
        } else {
            return nil
        }
        if case .pinned(let container, _) = place { spaceIDs.insert(container.spaceID) }
        var lines: [PinnedContainer: [PinnedLine]] = [:]
        for spaceID in spaceIDs where space(id: spaceID) != nil {
            lines[PinnedContainer(spaceID: spaceID, folderID: nil)] = pinnedLines(in: spaceID, folder: nil)
            for item in folderList(in: spaceID) {
                lines[PinnedContainer(spaceID: spaceID, folderID: item.folder.id)] = pinnedLines(in: spaceID, folder: item.folder.id)
            }
        }
        return (Reorder(tabs: tabs, folders: folders, lines: lines), line)
    }

    /// Whether moving the line there would change anything. Drop targets ask before they offer a place.
    func canMoveLine(_ lineID: UUID, to place: LinePlace) -> Bool {
        guard let request = reorder(for: lineID, to: place) else { return false }
        return request.reorder.moving(request.line, to: place) != nil
    }

    /// The container a line shows in, and its place there. Nil for Today, and for an Essential,
    /// which has `essentialIndex`.
    func lineContainer(of lineID: UUID) -> (container: PinnedContainer, index: Int, lines: [PinnedLine])? {
        let spaceID: UUID?
        if let folder = folder(id: lineID) {
            spaceID = folder.spaceID
        } else if let pair = pair(id: lineID) ?? pair(containing: lineID) {
            spaceID = pair.tabIDs.lazy.compactMap { self.tab(id: $0)?.spaceID }.first
        } else {
            spaceID = tab(id: lineID).flatMap { $0.tier == .pinned ? $0.spaceID : nil }
        }
        guard let spaceID else { return nil }
        let id = pair(containing: lineID)?.id ?? lineID
        let containers = [nil] + folderList(in: spaceID).map { Optional($0.folder.id) }
        for folderID in containers {
            let lines = pinnedLines(in: spaceID, folder: folderID)
            if let index = lines.firstIndex(where: { $0.id == id }) {
                return (PinnedContainer(spaceID: spaceID, folderID: folderID), index, lines)
            }
        }
        return nil
    }

    /// Where "Move up" (-1) or "Move down" (1) takes a line, within its container or among Essentials.
    /// Nil at either end, and for Today.
    func stepPlace(for lineID: UUID, by step: Int) -> LinePlace? {
        if let tab = tab(id: lineID), tab.tier == .essential {
            let ids = essentials.map(\.id)
            guard let index = ids.firstIndex(of: lineID) else { return nil }
            return Self.step(index, by: step, in: ids).map(LinePlace.essentials(before:))
        }
        guard let found = lineContainer(of: lineID) else { return nil }
        return Self.step(found.index, by: step, in: found.lines.map(\.id)).map { .pinned(found.container, before: $0) }
    }

    /// The id to move in front of, to step `index` by one: nil inside means the foot.
    private static func step(_ index: Int, by step: Int, in ids: [UUID]) -> UUID?? {
        if step < 0 {
            guard index > 0 else { return nil }
            return .some(ids[index - 1])
        }
        guard index < ids.count - 1 else { return nil }
        return .some(index + 2 < ids.count ? ids[index + 2] : nil)
    }

    /// The place just below a line in its container: above the next line, or at the foot.
    func place(after lineID: UUID, in container: PinnedContainer) -> LinePlace {
        let ids = pinnedLines(in: container.spaceID, folder: container.folderID).map(\.id)
        let next = ids.firstIndex(of: lineID).flatMap { ids.indices.contains($0 + 1) ? ids[$0 + 1] : nil }
        return .pinned(container, before: next)
    }

    /// The place at the head of a folder: above what's first in it.
    func placeAtHead(of folder: TabFolder) -> LinePlace {
        let first = pinnedLines(in: folder.spaceID, folder: folder.id).first?.id
        return .pinned(PinnedContainer(spaceID: folder.spaceID, folderID: folder.id), before: first)
    }

    /// The place just after an Essential.
    func place(afterEssential tabID: UUID) -> LinePlace {
        let ids = essentials.map(\.id)
        let next = ids.firstIndex(of: tabID).flatMap { ids.indices.contains($0 + 1) ? ids[$0 + 1] : nil }
        return .essentials(before: next)
    }

    private func orderedMembers(of pair: TabPair, where keep: (BrowserTab) -> Bool) -> [UUID] {
        tabs.filter { pair.tabIDs.contains($0.id) && keep($0) }.map(\.id)
    }

    #if DEBUG
    /// After a move, every container must read back as the lines the move meant.
    func checkReorder(_ lines: [PinnedContainer: [PinnedLine]]) {
        for (container, expected) in lines where space(id: container.spaceID) != nil {
            let actual = pinnedEntries(in: container.spaceID, folder: container.folderID).map(\.id)
            if actual != expected.map(\.id) {
                Self.reorderLog.fault("Reorder self-check: container \(container.folderID?.uuidString ?? "top", privacy: .public) reads \(actual.count) lines, expected \(expected.count), or out of order")
            }
        }
    }

    static let reorderLog = Logger(subsystem: "com.brainivy.spinebrowser", category: "reorder")
    #endif
}
