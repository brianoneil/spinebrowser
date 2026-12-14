import Foundation

/// The entry points: Arc's whole folder, the Markdown export, or a single sidebar file.
///
/// None of them throw. A missing file leaves its part of the plan empty; a file that's there
/// but won't parse is listed in `ImportPlan.unreadableFiles`; single items that won't read
/// are counted in `ImportPlan.skipped`.
public enum ArcImport {
    /// Arc's bundle identifier, for finding the app with `NSWorkspace`.
    public static let bundleIdentifier = "company.thebrowser.Browser"

    /// Where Arc keeps its data, relative to the home folder.
    public static let folderPathInHome = "Library/Application Support/Arc"

    /// Arc's folder in the real home folder, even from inside the app sandbox, where
    /// `NSHomeDirectory()` points at the container. Reading it still needs the person's grant.
    public static var defaultFolder: URL {
        #if os(macOS)
        var home = FileManager.default.homeDirectoryForCurrentUser
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            home = URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        #else
        // iOS has no Arc folder to reach; this keeps the property defined.
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        #endif
        return home.appendingPathComponent(folderPathInHome, isDirectory: true)
    }

    /// Reads everything from Arc's folder (`~/Library/Application Support/Arc`).
    public static func plan(arcFolder folder: URL) -> ImportPlan {
        let files = FileManager.default
        var plan = ImportPlan()
        func file(_ path: String) -> URL { folder.appendingPathComponent(path) }
        func exists(_ path: String) -> Bool { files.fileExists(atPath: file(path).path) }
        func load(_ path: String) -> Data? {
            guard exists(path) else { return nil }
            guard let data = try? Data(contentsOf: file(path)) else {
                plan.unreadableFiles.append(path)
                return nil
            }
            return data
        }

        let sidebarPath = "StorableSidebar.json"
        if let data = load(sidebarPath) {
            if let sidebar = ArcSidebarReader.read(data) {
                plan.spaces = sidebar.spaces
                plan.favorites = sidebar.favorites
                plan.profiles = sidebar.profiles
                plan.skipped += sidebar.skipped
            } else {
                plan.unreadableFiles.append(sidebarPath)
            }
        }

        // Profiles: the sidebar's, then any others Local State knows, default first.
        let names = load("User Data/Local State").map { ChromiumPreferencesReader.profileNames(localState: $0) } ?? [:]
        var directories = plan.profiles.map(\.directory)
        for directory in names.keys.sorted() where !directories.contains(directory) { directories.append(directory) }
        if exists("User Data/\(defaultProfileDirectory)"), !directories.contains(defaultProfileDirectory) {
            directories.append(defaultProfileDirectory)
        }
        if let index = directories.firstIndex(of: defaultProfileDirectory), index > 0 {
            directories.insert(directories.remove(at: index), at: 0)
        }
        plan.profiles = directories.map { ImportProfile(directory: $0, name: names[$0]) }

        for directory in directories where isSafeDirectoryName(directory) {
            let profilePath = "User Data/\(directory)"
            guard exists(profilePath) else { continue }

            let historyPath = "\(profilePath)/History"
            if exists(historyPath) {
                if let history = ChromiumHistoryReader.read(historyFile: file(historyPath), profile: directory) {
                    plan.visits += history.value
                    plan.skipped += history.skipped
                } else {
                    plan.unreadableFiles.append(historyPath)
                }
            }

            let preferences = ["Preferences", "Secure Preferences"].map { file("\(profilePath)/\($0)") }
            if let extensions = ArcExtensionsReader.read(
                extensionsFolder: file("\(profilePath)/Extensions"), preferences: preferences, profile: directory
            ) {
                plan.extensions += extensions.value
                plan.skipped += extensions.skipped
            }

            let preferencesPath = "\(profilePath)/Preferences"
            if plan.searchEngineHost == nil, let data = load(preferencesPath) {
                if let host = ChromiumPreferencesReader.searchEngineHost(preferences: data) {
                    plan.searchEngineHost = host
                } else {
                    plan.unreadableFiles.append(preferencesPath)
                }
            }
        }
        plan.visits.sort { $0.lastVisit > $1.lastVisit }

        let archivePath = "StorableArchiveItems.json"
        if let data = load(archivePath) {
            if let archive = ArcArchiveReader.read(data) {
                plan.archive = archive.value
                plan.skipped += archive.skipped
            } else {
                plan.unreadableFiles.append(archivePath)
            }
        }

        let routingPath = "StorableLinkRouting.json"
        if let data = load(routingPath) {
            if let rules = ArcLinkRoutingReader.read(data) {
                plan.linkRules = rules.value
                plan.skipped += rules.skipped
            } else {
                plan.unreadableFiles.append(routingPath)
            }
        }
        return plan
    }

    /// Reads the Markdown from Arc's "Export data".
    public static func plan(markdown: String) -> ImportPlan {
        ArcMarkdownReader.read(markdown)
    }

    /// Reads a copy of `StorableSidebar.json` on its own, such as one sent over by AirDrop.
    public static func plan(sidebarJSON data: Data) -> ImportPlan {
        ArcSidebarReader.read(data) ?? ImportPlan(unreadableFiles: ["StorableSidebar.json"])
    }

    /// Reads a single picked file: the sidebar JSON or the Markdown export, told apart by content.
    public static func plan(file url: URL) -> ImportPlan {
        guard let data = try? Data(contentsOf: url) else {
            return ImportPlan(unreadableFiles: [url.lastPathComponent])
        }
        if let sidebar = ArcSidebarReader.read(data) { return sidebar }
        guard let text = String(data: data, encoding: .utf8) else {
            return ImportPlan(unreadableFiles: [url.lastPathComponent])
        }
        let plan = ArcMarkdownReader.read(text)
        return plan.spaces.isEmpty ? ImportPlan(skipped: plan.skipped, unreadableFiles: [url.lastPathComponent]) : plan
    }

    /// A profile name from the sidebar becomes a path; refuse anything that could leave `User Data`.
    static func isSafeDirectoryName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }
}
