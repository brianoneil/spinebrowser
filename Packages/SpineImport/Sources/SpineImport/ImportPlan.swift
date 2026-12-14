import Foundation

/// Everything an import found, as plain values. Nothing here knows about the app:
/// the app decides how a plan merges into its own model.
///
/// Every part is optional at read time. A file that's missing leaves its part empty;
/// a file that's there but can't be parsed also lands in `unreadableFiles`.
/// Single items that can't be read are counted in `skipped`.
public struct ImportPlan: Sendable, Equatable {
    /// Spaces in sidebar order.
    public var spaces: [ImportSpace]
    /// Favorites, one group per profile, in the order Arc lists the profiles.
    public var favorites: [ImportFavorites]
    /// Pages from history, most recently visited first.
    public var visits: [ImportVisit]
    /// Archived tabs, in Arc's order.
    public var archive: [ImportArchivedTab]
    /// Installed Chrome Web Store extensions.
    public var extensions: [ImportExtension]
    /// The default search engine as a bare host, such as "google.com". Nil when unknown.
    public var searchEngineHost: String?
    /// Air Traffic Control rules.
    public var linkRules: [ImportLinkRule]
    /// Every profile the import saw, default profile first.
    public var profiles: [ImportProfile]
    /// How many single items couldn't be read. URLs dropped on purpose
    /// (`chrome://`, `arc://`, blank) aren't counted.
    public var skipped: Int
    /// Files that were there but couldn't be parsed, as paths relative to Arc's folder
    /// (or a short name such as "Markdown export").
    public var unreadableFiles: [String]

    public init(
        spaces: [ImportSpace] = [],
        favorites: [ImportFavorites] = [],
        visits: [ImportVisit] = [],
        archive: [ImportArchivedTab] = [],
        extensions: [ImportExtension] = [],
        searchEngineHost: String? = nil,
        linkRules: [ImportLinkRule] = [],
        profiles: [ImportProfile] = [],
        skipped: Int = 0,
        unreadableFiles: [String] = []
    ) {
        self.spaces = spaces
        self.favorites = favorites
        self.visits = visits
        self.archive = archive
        self.extensions = extensions
        self.searchEngineHost = searchEngineHost
        self.linkRules = linkRules
        self.profiles = profiles
        self.skipped = skipped
        self.unreadableFiles = unreadableFiles
    }

    /// True when the plan holds nothing worth importing.
    public var isEmpty: Bool {
        spaces.isEmpty && favorites.allSatisfy(\.tabs.isEmpty) && visits.isEmpty && archive.isEmpty
            && extensions.isEmpty && linkRules.isEmpty
    }

    /// The Favorites of one profile, empty when it has none.
    public func favorites(for profile: String) -> [ImportTab] {
        favorites.filter { $0.profile == profile }.flatMap(\.tabs)
    }
}

/// Arc's profile directory name for the default profile.
public let defaultProfileDirectory = "Default"

/// One Arc Space.
public struct ImportSpace: Sendable, Equatable, Identifiable {
    /// Arc's id for the Space. Stable across imports of the same Arc data.
    public var id: String
    /// The Space's name. Untitled Spaces get "Space N", numbered within their profile.
    public var name: String
    public var emoji: String?
    /// The average of the Space's theme colours, nil when it has no theme.
    /// The app picks the nearest of its own colours.
    public var themeColor: ImportColor?
    /// The profile's directory name: "Default", "Profile 1".
    public var profile: String
    /// The Space's Pinned tree, in sidebar order.
    public var items: [ImportItem]

    public init(id: String, name: String, emoji: String? = nil, themeColor: ImportColor? = nil,
                profile: String = defaultProfileDirectory, items: [ImportItem] = []) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.themeColor = themeColor
        self.profile = profile
        self.items = items
    }

    /// Every tab in the Pinned tree, folders and splits flattened, in order.
    public var allTabs: [ImportTab] { items.flatMap(\.allTabs) }
    /// Every folder in the Pinned tree, depth first.
    public var allFolders: [ImportFolder] { items.flatMap(\.allFolders) }
}

/// A colour with components from 0 to 1, in sRGB.
public struct ImportColor: Sendable, Equatable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// One entry in a Pinned tree.
public enum ImportItem: Sendable, Equatable {
    case tab(ImportTab)
    case folder(ImportFolder)
    case split(ImportSplit)

    /// The item's source id.
    public var id: String {
        switch self {
        case .tab(let tab): tab.id
        case .folder(let folder): folder.id
        case .split(let split): split.id
        }
    }

    /// Every tab in this item, flattened, in order.
    public var allTabs: [ImportTab] {
        switch self {
        case .tab(let tab): [tab]
        case .folder(let folder): folder.items.flatMap(\.allTabs)
        case .split(let split): split.tabs
        }
    }

    /// This item if it's a folder, plus every folder inside it, depth first.
    public var allFolders: [ImportFolder] {
        guard case .folder(let folder) = self else { return [] }
        return [folder] + folder.items.flatMap(\.allFolders)
    }
}

/// A tab: a page, or a `javascript:` bookmarklet.
public struct ImportTab: Sendable, Equatable, Identifiable {
    /// Arc's id for the item, or a path-based id for the Markdown export.
    public var id: String
    /// The URL, trimmed. Only `http`, `https` and `javascript:` survive.
    public var url: String
    /// The page's own title as Arc last saw it.
    public var title: String?
    /// The name the person gave the tab, nil when they didn't rename it.
    public var customName: String?

    public init(id: String, url: String, title: String? = nil, customName: String? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.customName = customName
    }

    /// True for a `javascript:` URL.
    public var isBookmarklet: Bool { url.lowercased().hasPrefix("javascript:") }
}

/// A folder in Pinned. Empty folders are kept: people keep them as placeholders.
public struct ImportFolder: Sendable, Equatable, Identifiable {
    public var id: String
    /// The folder's name, trimmed. Empty when Arc has none; the app names it.
    public var name: String
    public var items: [ImportItem]

    public init(id: String, name: String, items: [ImportItem] = []) {
        self.id = id
        self.name = name
        self.items = items
    }
}

/// A split view saved in Pinned. Arc allows up to four panes.
public struct ImportSplit: Sendable, Equatable, Identifiable {
    public var id: String
    /// The panes, left to right. Always at least two.
    public var tabs: [ImportTab]

    public init(id: String, tabs: [ImportTab]) {
        self.id = id
        self.tabs = tabs
    }
}

/// One profile's Favorites.
public struct ImportFavorites: Sendable, Equatable {
    /// The profile's directory name.
    public var profile: String
    public var tabs: [ImportTab]

    public init(profile: String, tabs: [ImportTab]) {
        self.profile = profile
        self.tabs = tabs
    }
}

/// One page from history.
public struct ImportVisit: Sendable, Equatable {
    public var url: String
    public var title: String?
    /// How many times the page was visited, as Chromium counts it.
    public var visitCount: Int
    public var firstVisit: Date
    public var lastVisit: Date
    /// Up to the last ten visit times, newest first.
    public var recentVisits: [Date]
    /// The profile directory the history came from.
    public var profile: String

    public init(url: String, title: String?, visitCount: Int, firstVisit: Date, lastVisit: Date,
                recentVisits: [Date], profile: String = defaultProfileDirectory) {
        self.url = url
        self.title = title
        self.visitCount = visitCount
        self.firstVisit = firstVisit
        self.lastVisit = lastVisit
        self.recentVisits = recentVisits
        self.profile = profile
    }
}

/// A tab from Arc's archive.
public struct ImportArchivedTab: Sendable, Equatable, Identifiable {
    public var id: String
    public var url: String
    public var title: String?
    public var customName: String?
    public var archivedAt: Date?
    /// The Space it was archived from. Nil for Little Arc and unknown sources.
    public var spaceID: String?
    public var reason: ImportArchiveReason?

    public init(id: String, url: String, title: String? = nil, customName: String? = nil,
                archivedAt: Date? = nil, spaceID: String? = nil, reason: ImportArchiveReason? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.customName = customName
        self.archivedAt = archivedAt
        self.spaceID = spaceID
        self.reason = reason
    }
}

/// Why Arc archived a tab.
public enum ImportArchiveReason: String, Sendable, Equatable {
    /// Arc's timer shelved it.
    case automatic = "auto"
    /// The person closed or archived it.
    case manual
}

/// An installed extension.
public struct ImportExtension: Sendable, Equatable, Identifiable {
    /// The Chrome Web Store id: 32 letters from a to p.
    public var id: String
    /// The name, with `__MSG_x__` names resolved. Falls back to the id.
    public var name: String
    public var version: String?
    /// The profile directory it's installed in.
    public var profile: String

    public init(id: String, name: String, version: String? = nil, profile: String = defaultProfileDirectory) {
        self.id = id
        self.name = name
        self.version = version
        self.profile = profile
    }

    /// The extension's Chrome Web Store page.
    public var webStoreURL: URL { URL(string: "https://chromewebstore.google.com/detail/\(id)")! }
}

/// An Air Traffic Control rule: links whose URL contains `match` open in `destination`.
public struct ImportLinkRule: Sendable, Equatable, Identifiable {
    public var id: String
    /// Text the link's URL must contain, such as "meet.google.com".
    public var match: String
    public var destination: ImportLinkDestination

    public init(id: String, match: String, destination: ImportLinkDestination) {
        self.id = id
        self.match = match
        self.destination = destination
    }
}

/// Where a routed link opens.
public enum ImportLinkDestination: Sendable, Equatable {
    /// A specific Space, by Arc's Space id.
    case space(String)
    /// Whichever Space was used last.
    case mostRecentSpace
    /// Arc's Little Arc window. Spine has no equivalent; the app decides.
    case littleArc
}

/// A Chromium profile.
public struct ImportProfile: Sendable, Equatable, Identifiable {
    /// The directory name: "Default", "Profile 1".
    public var directory: String
    /// The display name from Local State, when it has one.
    public var name: String?

    public init(directory: String, name: String? = nil) {
        self.directory = directory
        self.name = name
    }

    public var id: String { directory }
    public var isDefault: Bool { directory == defaultProfileDirectory }
}

/// A reader's output for one file: the values it read and how many items it skipped.
public struct ImportPart<Value: Sendable & Equatable>: Sendable, Equatable {
    public var value: Value
    public var skipped: Int

    public init(_ value: Value, skipped: Int = 0) {
        self.value = value
        self.skipped = skipped
    }
}
