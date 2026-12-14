import CryptoKit
import Foundation

/// The kinds of record Spine keeps in iCloud. Each is its own CloudKit record type.
public enum SyncKind: String, Codable, CaseIterable, Sendable {
    case space = "Space"
    case folder = "Folder"
    case tab = "KeptTab"
    case visit = "Visit"
    case device = "Device"
}

/// A record's identity: its kind and a key unique within the kind.
/// The CloudKit record name is `kind.key`, so kinds never collide.
public struct SyncID: Hashable, Codable, Sendable, CustomStringConvertible {
    public var kind: SyncKind
    public var key: String

    public init(_ kind: SyncKind, _ key: String) {
        self.kind = kind
        self.key = key
    }

    public var recordName: String { "\(kind.rawValue).\(key)" }
    public var description: String { recordName }

    public init?(recordName: String) {
        guard let dot = recordName.firstIndex(of: "."),
              let kind = SyncKind(rawValue: String(recordName[..<dot])) else { return nil }
        self.init(kind, String(recordName[recordName.index(after: dot)...]))
    }
}

/// A Space as every device shares it.
public struct SyncedSpace: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var emoji: String
    /// The binding's raw value. Kept as a string so a cloth added later survives an older build.
    public var binding: String
    /// Position in the Space list.
    public var order: Int

    public init(id: UUID, name: String, emoji: String, binding: String, order: Int) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.binding = binding
        self.order = order
    }
}

/// A folder in a Space's Pinned, as every device shares it. Whether it's open in the Sidebar
/// is each device's own habit and doesn't travel.
public struct SyncedFolder: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var spaceID: UUID
    /// The folder this one sits in. Nil at the top of Pinned.
    public var parentID: UUID?
    /// The tab this folder sits just above, among the tabs beside it. Nil puts it after them.
    public var beforeTabID: UUID?
    /// Position among the folders with the same Space, parent and anchor.
    public var order: Int

    public init(id: UUID, name: String, spaceID: UUID, parentID: UUID? = nil, beforeTabID: UUID? = nil, order: Int = 0) {
        self.id = id
        self.name = name
        self.spaceID = spaceID
        self.parentID = parentID
        self.beforeTabID = beforeTabID
        self.order = order
    }
}

/// An Essential or a Pinned tab: the part of the Spine every device shares.
public struct SyncedTab: Codable, Equatable, Sendable {
    public enum Tier: String, Codable, Sendable {
        case essential, pinned
    }

    public var id: UUID
    public var url: URL
    public var title: String
    public var tier: Tier
    /// Nil for Essentials.
    public var spaceID: UUID?
    /// Position among the tabs of its tier and Space.
    public var order: Int
    public var tileHex: UInt32?
    public var glyph: String?
    /// The Pinned folder the tab is filed in. Nil at the top of Pinned, and for Essentials.
    public var folderID: UUID?
    /// A name the person gave the tab. Nil follows the page's title.
    public var customTitle: String?
    /// Read from a payload written by a build that predates folders, which has no `folderID` or
    /// `customTitle` keys at all. The coordinator fills those in from what it knew. Never encoded,
    /// and not part of equality.
    public internal(set) var isFromOlderBuild = false

    public init(id: UUID, url: URL, title: String, tier: Tier, spaceID: UUID?, order: Int,
                tileHex: UInt32? = nil, glyph: String? = nil, folderID: UUID? = nil, customTitle: String? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.tier = tier
        self.spaceID = spaceID
        self.order = order
        self.tileHex = tileHex
        self.glyph = glyph
        self.folderID = folderID
        self.customTitle = customTitle
    }

    private enum CodingKeys: String, CodingKey {
        case id, url, title, tier, spaceID, order, tileHex, glyph, folderID, customTitle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        url = try c.decode(URL.self, forKey: .url)
        title = try c.decode(String.self, forKey: .title)
        tier = try c.decode(Tier.self, forKey: .tier)
        spaceID = try c.decodeIfPresent(UUID.self, forKey: .spaceID)
        order = try c.decode(Int.self, forKey: .order)
        tileHex = try c.decodeIfPresent(UInt32.self, forKey: .tileHex)
        glyph = try c.decodeIfPresent(String.self, forKey: .glyph)
        folderID = try? c.decodeIfPresent(UUID.self, forKey: .folderID)
        customTitle = try? c.decodeIfPresent(String.self, forKey: .customTitle)
        isFromOlderBuild = !c.contains(.folderID) && !c.contains(.customTitle)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(url, forKey: .url)
        try c.encode(title, forKey: .title)
        try c.encode(tier, forKey: .tier)
        try c.encodeIfPresent(spaceID, forKey: .spaceID)
        try c.encode(order, forKey: .order)
        try c.encodeIfPresent(tileHex, forKey: .tileHex)
        try c.encodeIfPresent(glyph, forKey: .glyph)
        // Written even when empty, so a payload without them is known to come from an older build.
        try c.encode(folderID, forKey: .folderID)
        try c.encode(customTitle, forKey: .customTitle)
    }

    public static func == (a: SyncedTab, b: SyncedTab) -> Bool {
        a.id == b.id && a.url == b.url && a.title == b.title && a.tier == b.tier && a.spaceID == b.spaceID
            && a.order == b.order && a.tileHex == b.tileHex && a.glyph == b.glyph
            && a.folderID == b.folderID && a.customTitle == b.customTitle
    }
}

/// One page in one Space's history, with the stats that rank it.
public struct SyncedVisit: Codable, Equatable, Sendable {
    public var url: URL
    public var title: String
    public var spaceID: UUID
    public var visitCount: Int
    public var firstVisitedAt: Date
    public var lastVisitedAt: Date
    /// The latest visits, oldest first.
    public var recentVisits: [Date]

    public static let recentCap = 10

    public init(url: URL, title: String, spaceID: UUID, visitCount: Int, firstVisitedAt: Date,
                lastVisitedAt: Date, recentVisits: [Date]) {
        self.url = url
        self.title = title
        self.spaceID = spaceID
        self.visitCount = visitCount
        self.firstVisitedAt = firstVisitedAt
        self.lastVisitedAt = lastVisitedAt
        self.recentVisits = recentVisits
    }

    /// The record key: a hash of Space and address, since an address can outrun CloudKit's
    /// 255-character record names.
    public static func key(spaceID: UUID, url: URL) -> String {
        let digest = SHA256.hash(data: Data("\(spaceID.uuidString) \(url.absoluteString)".utf8))
        return digest.prefix(20).map { String(format: "%02x", $0) }.joined()
    }

    public var key: String { Self.key(spaceID: spaceID, url: url) }

    /// Two devices' view of one page. Visits union, so neither device's visits are lost;
    /// the count never goes below what either device saw.
    public static func merge(_ a: SyncedVisit, _ b: SyncedVisit) -> SyncedVisit {
        let newer = a.lastVisitedAt >= b.lastVisitedAt ? a : b
        let older = newer == a ? b : a
        var recent: [Date] = []
        for date in (a.recentVisits + b.recentVisits).sorted() where recent.last.map({ date.timeIntervalSince($0) > 0.001 }) ?? true {
            recent.append(date)
        }
        recent = Array(recent.suffix(recentCap))
        return SyncedVisit(
            url: newer.url,
            title: newer.title.isEmpty ? older.title : newer.title,
            spaceID: newer.spaceID,
            visitCount: max(a.visitCount, b.visitCount, recent.count),
            firstVisitedAt: min(a.firstVisitedAt, b.firstVisitedAt),
            lastVisitedAt: max(a.lastVisitedAt, b.lastVisitedAt),
            recentVisits: recent
        )
    }
}

/// A tab open on one device, as the others see it.
public struct RemoteTab: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var url: URL
    public var title: String
    public var spaceID: UUID?
    public var lastActiveAt: Date
    public var tileHex: UInt32?

    public init(id: UUID, url: URL, title: String, spaceID: UUID?, lastActiveAt: Date, tileHex: UInt32? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.spaceID = spaceID
        self.lastActiveAt = lastActiveAt
        self.tileHex = tileHex
    }
}

/// What one device has open. Each device writes only its own.
public struct DeviceTabs: Codable, Equatable, Sendable {
    public enum Platform: String, Codable, Sendable {
        case mac, iPhone, iPad, unknown

        public init(from decoder: Decoder) throws {
            self = Platform(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public var deviceID: UUID
    public var name: String
    public var platform: Platform
    public var tabs: [RemoteTab]

    /// A device publishes at most this many tabs, most recent first.
    public static let tabCap = 100

    public init(deviceID: UUID, name: String, platform: Platform, tabs: [RemoteTab]) {
        self.deviceID = deviceID
        self.name = name
        self.platform = platform
        self.tabs = Array(tabs.sorted { $0.lastActiveAt > $1.lastActiveAt }.prefix(Self.tabCap))
    }
}

/// Any synced value.
public enum SyncValue: Codable, Equatable, Sendable {
    case space(SyncedSpace)
    case folder(SyncedFolder)
    case tab(SyncedTab)
    case visit(SyncedVisit)
    case device(DeviceTabs)

    public var id: SyncID {
        switch self {
        case .space(let space): SyncID(.space, space.id.uuidString)
        case .folder(let folder): SyncID(.folder, folder.id.uuidString)
        case .tab(let tab): SyncID(.tab, tab.id.uuidString)
        case .visit(let visit): SyncID(.visit, visit.key)
        case .device(let device): SyncID(.device, device.deviceID.uuidString)
        }
    }

    /// The value alone, as the record's payload.
    public func payload() throws -> Data {
        // Default date coding round-trips a Date exactly, so a value read back compares equal to the one sent.
        let encoder = JSONEncoder()
        switch self {
        case .space(let v): return try encoder.encode(v)
        case .folder(let v): return try encoder.encode(v)
        case .tab(let v): return try encoder.encode(v)
        case .visit(let v): return try encoder.encode(v)
        case .device(let v): return try encoder.encode(v)
        }
    }

    public init(kind: SyncKind, payload: Data) throws {
        let decoder = JSONDecoder()
        switch kind {
        case .space: self = .space(try decoder.decode(SyncedSpace.self, from: payload))
        case .folder: self = .folder(try decoder.decode(SyncedFolder.self, from: payload))
        case .tab: self = .tab(try decoder.decode(SyncedTab.self, from: payload))
        case .visit: self = .visit(try decoder.decode(SyncedVisit.self, from: payload))
        case .device: self = .device(try decoder.decode(DeviceTabs.self, from: payload))
        }
    }
}

/// A record as the server holds it: the value, when it last changed, and the server's own
/// bookkeeping (CloudKit system fields), opaque to everything but the transport.
public struct RemoteRecord: Equatable, Sendable {
    public var value: SyncValue
    public var modifiedAt: Date
    public var systemFields: Data?

    public init(value: SyncValue, modifiedAt: Date, systemFields: Data?) {
        self.value = value
        self.modifiedAt = modifiedAt
        self.systemFields = systemFields
    }
}
