import CryptoKit
import Foundation

/// The kinds of record Spine keeps in iCloud. Each is its own CloudKit record type.
public enum SyncKind: String, Codable, CaseIterable, Sendable {
    case space = "Space"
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

    public init(id: UUID, url: URL, title: String, tier: Tier, spaceID: UUID?, order: Int,
                tileHex: UInt32? = nil, glyph: String? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.tier = tier
        self.spaceID = spaceID
        self.order = order
        self.tileHex = tileHex
        self.glyph = glyph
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
    case tab(SyncedTab)
    case visit(SyncedVisit)
    case device(DeviceTabs)

    public var id: SyncID {
        switch self {
        case .space(let space): SyncID(.space, space.id.uuidString)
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
        case .tab(let v): return try encoder.encode(v)
        case .visit(let v): return try encoder.encode(v)
        case .device(let v): return try encoder.encode(v)
        }
    }

    public init(kind: SyncKind, payload: Data) throws {
        let decoder = JSONDecoder()
        switch kind {
        case .space: self = .space(try decoder.decode(SyncedSpace.self, from: payload))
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
