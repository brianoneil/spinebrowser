import Foundation

/// A named set of website data: cookies, sign-ins, local storage, caches. Each Space uses one.
///
/// Main, the profile every Space starts on, is WebKit's default data store and has no record here:
/// a Space whose `profileID` is nil uses it. Every other profile is a persistent
/// `WKWebsiteDataStore` with the profile's id as its identifier. Profiles stay on this device;
/// cookies don't sync.
struct Profile: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String

    /// What the built-in profile is called. It can't be renamed or deleted.
    static let mainName = "Main"
    static let untitled = "New profile"
}

extension Library {
    /// The profile's name, or Main's for nil and for a profile that's gone.
    func profileName(_ profileID: UUID?) -> String {
        profiles.first { $0.id == profileID }?.name ?? Profile.mainName
    }

    /// The profile a Space uses. Nil is Main, as is a profile that no longer exists.
    func profileID(forSpace spaceID: UUID?) -> UUID? {
        guard let id = spaces.first(where: { $0.id == spaceID })?.profileID,
              profiles.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// The profile a tab's page runs under: its Space's. Essentials belong to no Space and use Main.
    func profileID(for tab: BrowserTab) -> UUID? {
        tab.tier == .essential ? nil : profileID(forSpace: tab.spaceID)
    }
}
