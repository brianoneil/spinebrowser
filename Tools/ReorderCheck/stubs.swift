import Foundation

enum TabTier: String { case essential, pinned, today }

struct BrowserTab: Equatable {
    var id = UUID()
    var title: String
    var tier: TabTier
    var spaceID: UUID?
    var lastActiveAt = Date(timeIntervalSince1970: 0)
    var folderID: UUID?
}

struct TabFolder: Equatable {
    var id = UUID()
    var name: String
    var spaceID: UUID
    var parentID: UUID?
    var beforeTabID: UUID?
}

struct TabPair { var id = UUID(); var tabIDs: [UUID] }

enum SpineEntry {
    case tab(BrowserTab), pair(TabPair), folder(TabFolder)
    var id: UUID { switch self { case .tab(let t): t.id; case .pair(let p): p.id; case .folder(let f): f.id } }
}

/// A copy of Library's folder lookups and pinnedEntries, to read arrays back as lines.
struct Model {
    var tabs: [BrowserTab]
    var folders: [TabFolder]
    var pairs: [TabPair] = []

    func tab(id: UUID) -> BrowserTab? { tabs.first { $0.id == id } }
    func folder(id: UUID?) -> TabFolder? { folders.first { $0.id == id } }
    func pinned(in s: UUID) -> [BrowserTab] { tabs.filter { $0.tier == .pinned && $0.spaceID == s } }
    func pair(containing id: UUID) -> TabPair? { pairs.first { $0.tabIDs.contains(id) } }
    func home(of tab: BrowserTab) -> UUID? {
        guard tab.tier == .pinned, let f = folder(id: tab.folderID), f.spaceID == tab.spaceID else { return nil }
        return f.id
    }
    func ancestors(of folder: TabFolder) -> [UUID] {
        var chain: [UUID] = []; var next = folder.parentID
        while let id = next, id != folder.id, !chain.contains(id), let up = self.folder(id: id) { chain.append(id); next = up.parentID }
        return chain
    }
    func parent(of folder: TabFolder) -> UUID? {
        guard let p = self.folder(id: folder.parentID), p.spaceID == folder.spaceID, p.id != folder.id, !ancestors(of: p).contains(folder.id) else { return nil }
        return p.id
    }
    func pairAnchors(in s: UUID) -> [UUID: UUID] {
        var a: [UUID: UUID] = [:]
        for t in tabs where t.tier != .essential && t.spaceID == s {
            guard let p = pair(containing: t.id), a[p.id] == nil else { continue }
            a[p.id] = t.id
        }
        return a
    }
    func pinnedEntries(in s: UUID, folder fid: UUID?) -> [SpineEntry] {
        let anchors = pairAnchors(in: s)
        var waiting = folders.filter { $0.spaceID == s && parent(of: $0) == fid }
        var lines: [SpineEntry] = []
        for tab in pinned(in: s) where home(of: tab) == fid {
            lines += waiting.filter { $0.beforeTabID == tab.id }.map(SpineEntry.folder)
            waiting.removeAll { $0.beforeTabID == tab.id }
            if let p = pair(containing: tab.id) { if anchors[p.id] == tab.id { lines.append(.pair(p)) } } else { lines.append(.tab(tab)) }
        }
        return lines + waiting.map(SpineEntry.folder)
    }
    func folderIDs(in s: UUID, under fid: UUID?) -> [UUID] {
        pinnedEntries(in: s, folder: fid).flatMap { e -> [UUID] in
            guard case .folder(let f) = e else { return [] }
            return [f.id] + folderIDs(in: s, under: f.id)
        }
    }
    func lines(in s: UUID, folder fid: UUID?) -> [PinnedLine] {
        pinnedEntries(in: s, folder: fid).map { e in
            switch e {
            case .tab(let t): .tab(t.id)
            case .pair(let p): .pair(p.id, tabs: tabs.filter { p.tabIDs.contains($0.id) && $0.tier != .essential && $0.spaceID == s }.map(\.id))
            case .folder(let f): .folder(f.id)
            }
        }
    }
    func allLines(_ spaces: [UUID]) -> [PinnedContainer: [PinnedLine]] {
        var out: [PinnedContainer: [PinnedLine]] = [:]
        for s in spaces {
            out[PinnedContainer(spaceID: s, folderID: nil)] = lines(in: s, folder: nil)
            for f in folderIDs(in: s, under: nil) { out[PinnedContainer(spaceID: s, folderID: f)] = lines(in: s, folder: f) }
        }
        return out
    }
    func reorder(_ spaces: [UUID]) -> Reorder { Reorder(tabs: tabs, folders: folders, lines: allLines(spaces)) }
}
