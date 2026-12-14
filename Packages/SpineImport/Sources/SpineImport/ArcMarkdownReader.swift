import Foundation

/// Reads the Markdown that Arc's "Export data" writes.
///
/// The export is lossy: it copies Favorites into every Space under `## Favorites`,
/// mixes them with that Space's top-level Pinned tabs, and drops names, emoji and colours.
/// The reader rebuilds the split with one rule: a link under `## Favorites` in every Space
/// is a Favorite, and the rest of that list are the Space's top-level Pinned tabs, in order.
/// Other `##` and deeper headings are folders, nested by heading depth, kept even when empty.
///
/// Arc's interleaving of tabs and folders is gone from the export, so within each level
/// the plan lists tabs first, then folders, both in the export's order.
/// With only one Space the rule can't tell the two apart, and every link under
/// `## Favorites` is a Favorite.
///
/// Ids are built from names (`markdown:Personal/Treks/Trek - 2026`), so the same export
/// read twice gives the same ids. Everything is filed under the default profile.
public enum ArcMarkdownReader {
    public static func read(_ text: String) -> ImportPlan {
        var parser = Parser()
        for line in text.components(separatedBy: .newlines) {
            parser.consume(line)
        }
        return parser.plan()
    }

    private final class FolderDraft {
        let id: String
        let name: String
        var tabs: [ImportTab] = []
        var folders: [FolderDraft] = []
        init(id: String, name: String) {
            self.id = id
            self.name = name
        }

        func items() -> [ImportItem] {
            tabs.map(ImportItem.tab) + folders.map { .folder(ImportFolder(id: $0.id, name: $0.name, items: $0.items())) }
        }
    }

    private struct SpaceDraft {
        let id: String
        let name: String
        var favorites: [ImportTab] = []
        let root: FolderDraft
        var stack: [(level: Int, folder: FolderDraft)] = []
        var inFavorites = false
    }

    private struct Parser {
        var spaces: [SpaceDraft] = []
        var skipped = 0
        var usedIDs: Set<String> = []

        mutating func uniqueID(_ base: String) -> String {
            var id = base
            var n = 2
            while usedIDs.contains(id) {
                id = "\(base)#\(n)"
                n += 1
            }
            usedIDs.insert(id)
            return id
        }

        mutating func consume(_ line: String) {
            if let (level, title) = heading(line) {
                if level == 1 {
                    let name = title.isEmpty ? "Space \(spaces.count + 1)" : title
                    let id = uniqueID("markdown:\(name)")
                    spaces.append(SpaceDraft(id: id, name: name, root: FolderDraft(id: id, name: name)))
                    return
                }
                guard !spaces.isEmpty else { return }
                var space = spaces.removeLast()
                if level == 2 && title.caseInsensitiveCompare("Favorites") == .orderedSame {
                    space.inFavorites = true
                    space.stack = []
                } else {
                    space.inFavorites = false
                    while let last = space.stack.last, last.level >= level { space.stack.removeLast() }
                    let parent = space.stack.last?.folder ?? space.root
                    let folder = FolderDraft(id: uniqueID("\(parent.id)/\(title)"), name: title)
                    parent.folders.append(folder)
                    space.stack.append((level, folder))
                }
                spaces.append(space)
                return
            }
            guard let body = listItem(line) else { return }
            guard !spaces.isEmpty else {
                skipped += 1
                return
            }
            let (url, title) = link(body)
            guard let url else {
                // A known scheme we don't keep (chrome://, about:) is dropped quietly.
                // A line that isn't a link at all is counted.
                if !hasScheme(body) { skipped += 1 }
                return
            }
            var space = spaces.removeLast()
            if space.inFavorites {
                space.favorites.append(ImportTab(id: "", url: url, title: title))
            } else {
                let parent = space.stack.last?.folder ?? space.root
                parent.tabs.append(ImportTab(id: uniqueID("\(parent.id)#\(url)"), url: url, title: title))
            }
            spaces.append(space)
        }

        mutating func plan() -> ImportPlan {
            var plan = ImportPlan(skipped: skipped)
            guard !spaces.isEmpty else { return plan }

            // A Favorite is a URL under `## Favorites` in every Space.
            var common = Set(spaces[0].favorites.map(\.url))
            for space in spaces.dropFirst() { common.formIntersection(space.favorites.map(\.url)) }
            var favorites: [ImportTab] = []
            var seen: Set<String> = []
            for tab in spaces[0].favorites where common.contains(tab.url) && seen.insert(tab.url).inserted {
                favorites.append(ImportTab(id: uniqueID("markdown:favorites#\(tab.url)"), url: tab.url, title: tab.title))
            }
            plan.favorites = [ImportFavorites(profile: defaultProfileDirectory, tabs: favorites)]

            for space in spaces {
                // The rest of the Favorites list is this Space's top-level Pinned tabs.
                var remaining = common
                var pinned: [ImportTab] = []
                for tab in space.favorites {
                    if remaining.remove(tab.url) != nil { continue }
                    pinned.append(ImportTab(id: uniqueID("\(space.id)#\(tab.url)"), url: tab.url, title: tab.title))
                }
                plan.spaces.append(ImportSpace(
                    id: space.id,
                    name: space.name,
                    profile: defaultProfileDirectory,
                    items: pinned.map(ImportItem.tab) + space.root.items()
                ))
            }
            plan.profiles = [ImportProfile(directory: defaultProfileDirectory)]
            return plan
        }
    }

    /// `## Title` → (2, "Title"). Needs a space after the hashes, as Markdown does.
    static func heading(_ line: String) -> (Int, String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard hashes > 0, hashes <= 6 else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var title = rest.trimmingCharacters(in: .whitespaces)
        // Closing hashes, as in `## Title ##`.
        while title.hasSuffix("#") { title.removeLast() }
        return (hashes, title.trimmingCharacters(in: .whitespaces))
    }

    /// The text after a list marker: `- `, `* `, `+ ` or `1. `.
    static func listItem(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if let first = trimmed.first, "-*+".contains(first) {
            let rest = trimmed.dropFirst()
            guard rest.first == " " || rest.first == "\t" else { return nil }
            let body = rest.trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : body
        }
        let digits = trimmed.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard let marker = rest.first, marker == "." || marker == ")" else { return nil }
        let after = rest.dropFirst()
        guard after.first == " " || after.first == "\t" else { return nil }
        let body = after.trimmingCharacters(in: .whitespaces)
        return body.isEmpty ? nil : body
    }

    /// A bare URL, `<url>`, or `[title](url)`.
    static func link(_ body: String) -> (url: String?, title: String?) {
        if body.hasPrefix("["), body.hasSuffix(")"), let split = body.range(of: "](", options: .backwards) {
            let title = String(body[body.index(after: body.startIndex)..<split.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            let url = String(body[split.upperBound..<body.index(before: body.endIndex)])
            let normalized = ImportURL.normalized(url)
            return (normalized, title.isEmpty || title == url ? nil : title)
        }
        if body.hasPrefix("<"), body.hasSuffix(">") {
            return (ImportURL.normalized(String(body.dropFirst().dropLast())), nil)
        }
        return (ImportURL.normalized(body), nil)
    }

    private static func hasScheme(_ body: String) -> Bool {
        var candidate = body
        if let open = body.range(of: "](", options: .backwards) { candidate = String(body[open.upperBound...]) }
        candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "<>() "))
        guard let colon = candidate.firstIndex(of: ":"), colon > candidate.startIndex else { return false }
        return candidate[..<colon].allSatisfy { $0.isLetter || $0.isNumber || "+-.".contains($0) }
    }
}
