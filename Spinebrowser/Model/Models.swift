import Foundation

enum TabTier: String, Codable {
    /// Global, never archives.
    case essential
    /// Per-space, never archives.
    case pinned
    /// Ephemeral, archives on a timer.
    case today
}

struct BrowserTab: Identifiable, Codable, Equatable {
    var id = UUID()
    var url: URL?
    var title: String
    var tier: TabTier
    /// Nil for Essentials, which show in every space.
    var spaceID: UUID?
    var createdAt = Date()
    var lastActiveAt = Date()
    /// Letter-tile color used until the site's real icon loads.
    var tileHex: UInt32?
    var glyph: String?
    /// The Pinned folder this tab is filed in. Nil at the top of Pinned, and in every other tier.
    var folderID: UUID?
    /// A name the person gave the tab. It wins over the page's title, which the page keeps writing to `title`.
    var customTitle: String?

    var host: String? {
        guard let host = url?.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if !title.isEmpty { return title }
        return host ?? (isBookmarklet ? Bookmarklet.untitled : "New tab")
    }
}

struct Space: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var emoji: String
    var binding: SpaceBinding
    /// The profile whose cookies and site data this space's tabs use. Nil is Main, WebKit's default
    /// store. Stays on this device: sync leaves it out.
    var profileID: UUID?
}

/// A folder in a Space's Pinned. Folders nest, and a tab points at the folder it's filed in.
struct TabFolder: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var spaceID: UUID
    /// The folder this one sits in. Nil at the top of Pinned.
    var parentID: UUID?
    /// The tab this folder sits just above, among the tabs beside it. Nil puts it after them.
    var beforeTabID: UUID?
    /// Open in the Sidebar, and as a subfolder in another folder's card.
    var isOpen = false

    static let untitled = "New folder"
}

struct ArchivedTab: Identifiable, Codable, Equatable {
    var id = UUID()
    var url: URL
    var title: String
    var spaceID: UUID?
    var archivedAt = Date()
    var tileHex: UInt32?

    var host: String? {
        guard let host = url.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// The Spine's four widths on the open display.
enum SpineState: String, Codable {
    case sidebar, spines, rail, hidden
}

/// A window onto a tab. One pane normally; two make the Pair.
struct Pane: Identifiable, Codable, Equatable {
    var id = UUID()
    var tabID: UUID?
    var spaceID: UUID
}

/// Two tabs kept side by side, like one tab. Picking either brings back both, each in its window.
struct TabPair: Identifiable, Codable, Equatable {
    var id = UUID()
    /// Left, then right.
    var tabIDs: [UUID]
    /// Where the divider rests, as a share of the page row. Nil rests it on the fold.
    var split: Double?
}

/// One line of the Spine: a tab, a Pair standing in for its two tabs, or a folder of Pinned tabs.
enum SpineEntry: Identifiable {
    case tab(BrowserTab)
    case pair(TabPair)
    case folder(TabFolder)

    var id: UUID {
        switch self {
        case .tab(let tab): tab.id
        case .pair(let pair): pair.id
        case .folder(let folder): folder.id
        }
    }
}

/// A link peeked at without opening a tab: a live page in a card over the other window.
/// It belongs to one window and never persists.
struct Glance: Identifiable, Equatable {
    let id = UUID()
    var url: URL
    /// The tab the link came from. Its window keeps focus.
    var sourceTabID: UUID?
    /// Where the finger pressed, in screen points, so the card grows from the link.
    var origin: CGPoint?
    var isLoading = true
    var progress: Double = 0
}

/// What a drag under way is carrying. Never persists.
enum DragCargo: Equatable {
    /// A tab picked up from the Spine or a window's bar.
    case tab(UUID)
    /// An image, link or text picked up from the page in this tab.
    case web(from: UUID)
    /// A Pinned folder picked up from the Sidebar or a card. It only moves within Pinned.
    case folder(UUID)
    /// A Pair picked up as one line. It only moves within Pinned.
    case pair(UUID)
}

/// The habits you set once. Auto-archive timing lives on the store with the archive it drives.
struct BrowserSettings: Codable, Equatable {
    enum Theme: String, Codable, CaseIterable, Identifiable {
        case system, day, night
        var id: String { rawValue }
    }

    var theme: Theme = .system
    var unloadsIdleTabs = true
    /// Switching away from a tab whose video is playing moves the video to Picture in Picture.
    var takesVideoAlong = true
    var blocksTrackers = true
    /// At night the desk goes OLED black. Pages and the Spine keep their tone.
    var trueBlackAtNight = false
    /// Duo, open: pages run under the system column, and its controls slide away while you read.
    var hidesControlsWhileReading = false
    /// The docked Sidebar's width, as last dragged.
    var sidebarWidth: CGFloat = Metrics.sidebarWidth
    var reader = ReaderPreferences()
    /// Pro: Spaces, Essentials, Pinned, history and open tabs go to iCloud and every install.
    var syncsWithICloud = false
    /// Where a search from the command bar goes. Local to this device.
    var searchEngine = SearchEngine.duckDuckGo
    /// The address Custom searches with, `%s` where the query goes. Empty until you set one.
    var customSearchTemplate = ""
    /// Page web views can be inspected: from Safari's Develop menu, and on the Mac from the page's own menu.
    var allowsWebInspector = false

    init() {}

    // Every key is optional on disk, so a setting added later never wipes the saved state.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BrowserSettings()
        theme = (try? c.decodeIfPresent(Theme.self, forKey: .theme)) ?? defaults.theme
        unloadsIdleTabs = (try? c.decodeIfPresent(Bool.self, forKey: .unloadsIdleTabs)) ?? defaults.unloadsIdleTabs
        takesVideoAlong = (try? c.decodeIfPresent(Bool.self, forKey: .takesVideoAlong)) ?? defaults.takesVideoAlong
        blocksTrackers = (try? c.decodeIfPresent(Bool.self, forKey: .blocksTrackers)) ?? defaults.blocksTrackers
        trueBlackAtNight = (try? c.decodeIfPresent(Bool.self, forKey: .trueBlackAtNight)) ?? defaults.trueBlackAtNight
        hidesControlsWhileReading = (try? c.decodeIfPresent(Bool.self, forKey: .hidesControlsWhileReading))
            ?? defaults.hidesControlsWhileReading
        sidebarWidth = (try? c.decodeIfPresent(CGFloat.self, forKey: .sidebarWidth))
            .map { min(max($0, Metrics.sidebarWidthRange.lowerBound), Metrics.sidebarWidthRange.upperBound) }
            ?? defaults.sidebarWidth
        reader = (try? c.decodeIfPresent(ReaderPreferences.self, forKey: .reader)) ?? defaults.reader
        syncsWithICloud = (try? c.decodeIfPresent(Bool.self, forKey: .syncsWithICloud)) ?? defaults.syncsWithICloud
        searchEngine = (try? c.decodeIfPresent(SearchEngine.self, forKey: .searchEngine)) ?? defaults.searchEngine
        customSearchTemplate = (try? c.decodeIfPresent(String.self, forKey: .customSearchTemplate))
            ?? defaults.customSearchTemplate
        allowsWebInspector = (try? c.decodeIfPresent(Bool.self, forKey: .allowsWebInspector)) ?? defaults.allowsWebInspector
    }
}

/// How Reader sets type. Its own theme, so a page can read sepia in a night browser.
struct ReaderPreferences: Codable, Equatable {
    enum Theme: String, Codable, CaseIterable, Identifiable {
        case match, day, sepia, night
        var id: String { rawValue }
    }

    enum Face: String, Codable, CaseIterable, Identifiable {
        case serif, sans
        var id: String { rawValue }
    }

    var theme: Theme = .match
    /// Night pages go OLED black. Reader only; the browser's desk has its own option.
    var trueBlack = false
    /// Body size in points, 15 to 24.
    var size = 18
    var face: Face = .serif

    static let sizes = 15...24

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ReaderPreferences()
        theme = (try? c.decodeIfPresent(Theme.self, forKey: .theme)) ?? defaults.theme
        trueBlack = (try? c.decodeIfPresent(Bool.self, forKey: .trueBlack)) ?? defaults.trueBlack
        size = ((try? c.decodeIfPresent(Int.self, forKey: .size)) ?? defaults.size).clamped(to: Self.sizes)
        face = (try? c.decodeIfPresent(Face.self, forKey: .face)) ?? defaults.face
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

// MARK: Forgiving decoding

// Saved state has to survive a downgrade or a damaged record. Lists decode record by record and
// enums fall back to a default, so one value an older build can't read costs that value, not the file.

/// Counts what a decode had to drop or replace. Persistence keeps a copy of the file when it isn't zero.
final class DecodeTally {
    var losses = 0

    static let key = CodingUserInfoKey(rawValue: "spinebrowser.decodeTally")!

    static func note(_ decoder: Decoder) {
        (decoder.userInfo[key] as? DecodeTally)?.losses += 1
    }
}

/// A list that skips the records it can't decode instead of failing as a whole.
struct LossyArray<Element: Decodable>: Decodable {
    var elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var elements: [Element] = []
        while !container.isAtEnd {
            let index = container.currentIndex
            if let element = try? container.decode(Element.self) {
                elements.append(element)
                continue
            }
            DecodeTally.note(decoder)
            _ = try? container.decode(Skip.self)
            // Never spin on a record the container won't step past.
            if container.currentIndex == index { break }
        }
        self.elements = elements
    }

    private struct Skip: Decodable {
        init(from decoder: Decoder) {}
    }
}

extension KeyedDecodingContainer {
    /// The records under `key` that decode, or nil when the key is missing or isn't a list.
    func decodeLossy<T: Decodable>(_ type: [T].Type, forKey key: Key) -> [T]? {
        decodeNoting(LossyArray<T>.self, forKey: key)?.elements
    }

    /// The value under `key`, or nil when it's missing or won't decode. A failed decode is tallied.
    func decodeNoting<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        do {
            return try decodeIfPresent(type, forKey: key)
        } catch {
            if let decoder = try? superDecoder(forKey: key) { DecodeTally.note(decoder) }
            return nil
        }
    }
}

extension RawRepresentable where RawValue == String {
    /// Decodes a saved case, reading one this build doesn't know as `fallback`.
    static func decode(from decoder: Decoder, fallback: Self) throws -> Self {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let value = Self(rawValue: raw) { return value }
        DecodeTally.note(decoder)
        return fallback
    }
}

extension TabTier {
    /// An unknown tier reads as Today, so the tab stays and archives in time rather than vanishing.
    init(from decoder: Decoder) throws { self = try .decode(from: decoder, fallback: .today) }
}

extension SpineState {
    init(from decoder: Decoder) throws { self = try .decode(from: decoder, fallback: .sidebar) }
}

extension SpaceBinding {
    init(from decoder: Decoder) throws { self = try .decode(from: decoder, fallback: .graphite) }
}

/// Live web state that never persists.
struct TabRuntime: Equatable {
    var currentURL: URL?
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var progress: Double = 0
    var isSecure = true
}

enum NavigationInput {
    /// Turns what the user typed into a destination: a URL when it reads like one, a search otherwise.
    /// Searches go to `engine`; Custom uses `customTemplate` and falls back to DuckDuckGo if it won't work.
    static func destination(for text: String, engine: SearchEngine, customTemplate: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // A script address is neither a place to go nor something to search for.
        guard !Bookmarklet.isScriptText(trimmed) else { return nil }
        if let url = explicitURL(trimmed) { return url }
        return engine.searchURL(for: trimmed, customTemplate: customTemplate)
    }

    /// The first web link in some text: a bare address, or one inside a sentence.
    static func firstLink(in text: String) -> URL? {
        if let url = explicitURL(text) { return url }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.matches(in: text, range: range).lazy
            .compactMap(\.url)
            .first { ["http", "https"].contains($0.scheme?.lowercased()) }
    }

    static func explicitURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" "), !Bookmarklet.isScriptText(trimmed) else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let hostPart = trimmed.split(separator: "/", maxSplits: 1).first.map(String.init) ?? trimmed
        let looksLikeHost = hostPart.contains(".") && !hostPart.hasPrefix(".") && !hostPart.hasSuffix(".")
        guard looksLikeHost || hostPart.hasPrefix("localhost") else { return nil }
        return URL(string: "https://" + trimmed)
    }
}
