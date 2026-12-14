import Foundation

/// Reads Arc's `StorableSidebar.json`: Spaces, their Pinned trees and Favorites.
///
/// The file is undocumented and changes between Arc versions. The rules follow
/// Firefox's `ArcMigrationUtils`, with two differences: empty folders are kept, and
/// split views stay together instead of flattening into plain tabs.
public enum ArcSidebarReader {
    /// The deepest level of a Pinned tree that's read. A container's direct children are level 1.
    public static let maxDepth = 32

    /// Reads the sidebar into a plan holding `spaces`, `favorites`, `profiles` and `skipped`.
    /// Returns nil when the data isn't a JSON object at all.
    public static func read(_ data: Data) -> ImportPlan? {
        guard let root = ArcValues.json(data) as? [String: Any] else { return nil }
        return read(root)
    }

    static func read(_ root: [String: Any]) -> ImportPlan {
        var plan = ImportPlan()
        var profiles: [String] = []
        func saw(_ profile: String) {
            if !profiles.contains(profile) { profiles.append(profile) }
        }

        let containers = (root["sidebar"] as? [String: Any])?["containers"]
        for (kind, value) in ArcValues.pairs(containers) {
            // `global` is the main sidebar. `littleBrowser` entries belong to Little Arc
            // windows, which only hold throwaway tabs.
            guard (kind as? [String: Any])?["global"] != nil else { continue }
            guard let container = value as? [String: Any] else {
                plan.skipped += 1
                continue
            }
            var tree = Tree(items: container["items"])

            for (marker, containerID) in ArcValues.pairs(container["topAppsContainerIDs"]) {
                guard let containerID = containerID as? String else {
                    tree.skipped += 1
                    continue
                }
                let profile = ArcValues.profile(marker)
                saw(profile)
                let tabs = tree.convert(root: containerID).flatMap(\.allTabs)
                if let index = plan.favorites.firstIndex(where: { $0.profile == profile }) {
                    plan.favorites[index].tabs += tabs
                } else {
                    plan.favorites.append(ImportFavorites(profile: profile, tabs: tabs))
                }
            }

            for (key, value) in ArcValues.pairs(container["spaces"]) {
                guard let space = value as? [String: Any] else {
                    tree.skipped += 1
                    continue
                }
                let profile = ArcValues.profile(space["profile"])
                saw(profile)
                let number = plan.spaces.filter { $0.profile == profile }.count + 1
                let items = pinnedContainerID(of: space).map { tree.convert(root: $0) } ?? []
                plan.spaces.append(ImportSpace(
                    id: ArcValues.text(space["id"]) ?? ArcValues.text(key) ?? "space-\(plan.spaces.count + 1)",
                    name: ArcValues.text(space["title"]) ?? "Space \(number)",
                    emoji: emoji(of: space),
                    themeColor: themeColor(of: space),
                    profile: profile,
                    items: items
                ))
            }
            plan.skipped += tree.skipped
        }

        if let index = profiles.firstIndex(of: defaultProfileDirectory), index > 0 {
            profiles.insert(profiles.remove(at: index), at: 0)
        }
        plan.profiles = profiles.map { ImportProfile(directory: $0) }
        return plan
    }

    /// The id of a Space's Pinned container. Older files list `containerIDs` as
    /// `"pinned", id`; newer ones list `newContainerIDs` as `{"pinned": {}}, id`.
    static func pinnedContainerID(of space: [String: Any]) -> String? {
        for (key, id) in ArcValues.pairs(space["containerIDs"]) where (key as? String) == "pinned" {
            if let id = id as? String { return id }
        }
        for (key, id) in ArcValues.pairs(space["newContainerIDs"]) where (key as? [String: Any])?["pinned"] != nil {
            if let id = id as? String { return id }
        }
        return nil
    }

    static func emoji(of space: [String: Any]) -> String? {
        let icon = (space["customInfo"] as? [String: Any])?["iconType"] as? [String: Any]
        if let emoji = ArcValues.text(icon?["emoji_v2"]) { return emoji }
        if let code = ArcValues.number(icon?["emoji"]), code > 0, code <= 0x10FFFF,
           let scalar = Unicode.Scalar(UInt32(code)) {
            return String(Character(scalar))
        }
        return nil
    }

    /// The average of the gradient's base colours, or the palette's mid tone when there's
    /// no gradient. Arc stores extended sRGB, so components are clamped to 0...1.
    static func themeColor(of space: [String: Any]) -> ImportColor? {
        guard let theme = (space["customInfo"] as? [String: Any])?["windowTheme"] as? [String: Any] else { return nil }
        let base = firstValue(forKey: "baseColors", in: theme["background"]) as? [Any] ?? []
        var colors = base.compactMap { color($0) }
        if colors.isEmpty {
            let palette = theme["primaryColorPalette"] as? [String: Any]
            if let tone = color(palette?["midTone"]) ?? color(palette?["shaded"]) { colors = [tone] }
        }
        guard !colors.isEmpty else { return nil }
        let count = Double(colors.count)
        return ImportColor(
            red: colors.map(\.red).reduce(0, +) / count,
            green: colors.map(\.green).reduce(0, +) / count,
            blue: colors.map(\.blue).reduce(0, +) / count
        )
    }

    private static func color(_ value: Any?) -> ImportColor? {
        guard let dict = value as? [String: Any],
              let red = ArcValues.number(dict["red"]),
              let green = ArcValues.number(dict["green"]),
              let blue = ArcValues.number(dict["blue"]) else { return nil }
        if let alpha = ArcValues.number(dict["alpha"]), alpha <= 0 { return nil }
        func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
        return ImportColor(red: clamp(red), green: clamp(green), blue: clamp(blue))
    }

    private static func firstValue(forKey key: String, in value: Any?, depth: Int = 0) -> Any? {
        guard depth < 12 else { return nil }
        if let dict = value as? [String: Any] {
            if let found = dict[key] { return found }
            for (_, child) in dict.sorted(by: { $0.key < $1.key }) {
                if let found = firstValue(forKey: key, in: child, depth: depth + 1) { return found }
            }
        } else if let list = value as? [Any] {
            for child in list {
                if let found = firstValue(forKey: key, in: child, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    /// The sidebar's items, indexed by id, and the walk that turns them into a tree.
    struct Tree {
        var byID: [String: [String: Any]] = [:]
        var order: [String] = []
        var skipped = 0

        init(items: Any?) {
            for (_, value) in ArcValues.pairs(items) {
                guard let item = value as? [String: Any], let id = item["id"] as? String, !id.isEmpty else {
                    skipped += 1
                    continue
                }
                if byID[id] == nil { order.append(id) }
                byID[id] = item
            }
        }

        /// Children come from `childrenIds`. When that names nothing readable, they come
        /// from items whose `parentID` matches, in file order.
        mutating func children(of parentID: String) -> [[String: Any]] {
            let ids = byID[parentID]?["childrenIds"] as? [Any] ?? []
            var missing = 0
            let listed: [[String: Any]] = ids.compactMap { id in
                guard let id = id as? String, let item = byID[id] else {
                    missing += 1
                    return nil
                }
                return item
            }
            if !listed.isEmpty {
                skipped += missing
                return listed
            }
            return order.compactMap { id in
                guard let item = byID[id], (item["parentID"] as? String) == parentID else { return nil }
                return item
            }
        }

        /// The tree under a container. Each root gets its own visited set.
        mutating func convert(root: String) -> [ImportItem] {
            var visited: Set<String> = [root]
            return convert(parentID: root, level: 1, visited: &visited)
        }

        private mutating func convert(parentID: String, level: Int, visited: inout Set<String>) -> [ImportItem] {
            let children = children(of: parentID)
            guard level <= ArcSidebarReader.maxDepth else {
                skipped += children.filter { !visited.contains($0["id"] as? String ?? "") }.count
                return []
            }
            var result: [ImportItem] = []
            for item in children {
                guard let id = item["id"] as? String else { continue }
                guard visited.insert(id).inserted else {
                    // A cycle, or an item listed under two parents.
                    skipped += 1
                    continue
                }
                guard let data = item["data"] as? [String: Any] else {
                    skipped += 1
                    continue
                }
                if let tab = data["tab"] {
                    if let tab = ArcSidebarReader.tab(item: item, tab: tab, id: id, skipped: &skipped) {
                        result.append(.tab(tab))
                    }
                } else if data["list"] != nil {
                    let items = convert(parentID: id, level: level + 1, visited: &visited)
                    result.append(.folder(ImportFolder(id: id, name: ArcValues.text(item["title"]) ?? "", items: items)))
                } else if data["splitView"] != nil {
                    let tabs = convert(parentID: id, level: level + 1, visited: &visited).flatMap(\.allTabs)
                    switch tabs.count {
                    case 0: break
                    case 1: result.append(.tab(tabs[0]))
                    default: result.append(.split(ImportSplit(id: id, tabs: tabs)))
                    }
                } else {
                    // Easels, notes and kinds newer than this reader.
                    skipped += 1
                }
            }
            return result
        }
    }

    /// A tab item. A filtered URL (`chrome://`, blank) is dropped without counting;
    /// a tab with no URL field at all is counted as skipped.
    static func tab(item: [String: Any], tab: Any, id: String, skipped: inout Int) -> ImportTab? {
        guard let tab = tab as? [String: Any], let raw = tab["savedURL"] as? String else {
            skipped += 1
            return nil
        }
        guard let url = ImportURL.normalized(raw) else { return nil }
        return ImportTab(
            id: id,
            url: url,
            title: ArcValues.text(tab["savedTitle"]),
            customName: ArcValues.text(item["title"])
        )
    }
}
