import Foundation

/// Reads a Chromium profile's `Extensions` folder: one `ImportExtension` per installed
/// Chrome Web Store extension.
///
/// The layout is `Extensions/<id>/<version>/manifest.json`. When an id has several
/// version folders, the highest version wins. Names like `__MSG_extensionName__`
/// resolve from `_locales/<default_locale>/messages.json`.
///
/// Chromium's built-in component extensions (the PDF viewer, Arc's own helpers) are left
/// out. They're told apart by the profile's `Preferences` and `Secure Preferences`:
/// `extensions.settings.<id>.location` is 5 (component) or 10 (external component), or
/// `was_installed_by_default` is true. Component extensions usually live inside the app
/// bundle and never appear in this folder; the check covers the ones that do.
public enum ArcExtensionsReader {
    /// Reads `folder`. `preferences` are the profile's preference files, read only to spot
    /// component extensions; missing ones are fine. Returns nil when the folder is missing.
    public static func read(extensionsFolder folder: URL, preferences: [URL] = [],
                            profile: String = defaultProfileDirectory) -> ImportPart<[ImportExtension]>? {
        let files = FileManager.default
        guard let ids = try? files.contentsOfDirectory(atPath: folder.path) else { return nil }
        let builtIn = builtInIDs(preferences)
        var extensions: [ImportExtension] = []
        var skipped = 0
        for id in ids.sorted() where isWebStoreID(id) && !builtIn.contains(id) {
            let idFolder = folder.appendingPathComponent(id, isDirectory: true)
            let versions = (try? files.contentsOfDirectory(atPath: idFolder.path)) ?? []
            let candidates = versions.sorted { compareVersions($0, $1) == .orderedDescending }
            var read = false
            for version in candidates {
                let versionFolder = idFolder.appendingPathComponent(version, isDirectory: true)
                guard let data = try? Data(contentsOf: versionFolder.appendingPathComponent("manifest.json")),
                      let manifest = ArcValues.json(data) as? [String: Any] else { continue }
                extensions.append(ImportExtension(
                    id: id,
                    name: name(manifest, folder: versionFolder) ?? id,
                    version: ArcValues.text(manifest["version"]),
                    profile: profile
                ))
                read = true
                break
            }
            if !read { skipped += 1 }
        }
        return ImportPart(extensions, skipped: skipped)
    }

    /// Chrome Web Store ids are 32 letters from a to p.
    static func isWebStoreID(_ id: String) -> Bool {
        id.count == 32 && id.allSatisfy { ("a"..."p").contains($0) }
    }

    static func builtInIDs(_ preferences: [URL]) -> Set<String> {
        var ids: Set<String> = []
        for file in preferences {
            guard let data = try? Data(contentsOf: file),
                  let root = ArcValues.json(data) as? [String: Any],
                  let settings = (root["extensions"] as? [String: Any])?["settings"] as? [String: Any] else { continue }
            for (id, value) in settings {
                guard let setting = value as? [String: Any] else { continue }
                let location = ArcValues.number(setting["location"]).map(Int.init)
                if location == 5 || location == 10 || (setting["was_installed_by_default"] as? Bool) == true {
                    ids.insert(id)
                }
            }
        }
        return ids
    }

    /// The manifest's name, resolving `__MSG_key__` from the default locale, then "en".
    static func name(_ manifest: [String: Any], folder: URL) -> String? {
        for key in ["name", "short_name"] {
            guard let raw = ArcValues.text(manifest[key]) else { continue }
            guard raw.hasPrefix("__MSG_"), raw.hasSuffix("__"), raw.count > 8 else { return raw }
            let messageKey = String(raw.dropFirst(6).dropLast(2)).lowercased()
            let locales = [ArcValues.text(manifest["default_locale"]), "en", "en_US"].compactMap { $0 }
            for locale in locales {
                let file = folder.appendingPathComponent("_locales/\(locale)/messages.json")
                guard let data = try? Data(contentsOf: file),
                      let messages = ArcValues.json(data) as? [String: Any] else { continue }
                // Chromium matches message keys without regard to case.
                for (key, value) in messages where key.lowercased() == messageKey {
                    if let message = ArcValues.text((value as? [String: Any])?["message"]) { return message }
                }
            }
        }
        return nil
    }

    /// Compares version folder names such as "1.45.0_0" by their numbers.
    static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        func parts(_ s: String) -> [Int] {
            s.split(whereSeparator: { $0 == "." || $0 == "_" }).map { Int($0) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for index in 0..<max(x.count, y.count) {
            let l = index < x.count ? x[index] : 0
            let r = index < y.count ? y[index] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return a.compare(b)
    }
}

/// Reads Chromium's `Preferences` and `Local State` files.
public enum ChromiumPreferencesReader {
    /// The default search engine's host from a profile's `Preferences`, without "www.",
    /// such as "google.com". When no default is stored, Chromium searches with Google,
    /// so the answer is "google.com". Nil when the data isn't JSON.
    public static func searchEngineHost(preferences data: Data) -> String? {
        guard let root = ArcValues.json(data) as? [String: Any] else { return nil }
        let provider = root["default_search_provider_data"] as? [String: Any]
        let template = (provider?["template_url_data"] ?? provider?["mirrored_template_url_data"]) as? [String: Any]
        if let url = ArcValues.text(template?["url"]), let host = host(ofTemplate: url) { return host }
        if let keyword = ArcValues.text(template?["keyword"]), keyword.contains("."), !keyword.contains(" "),
           let host = host(ofTemplate: "https://\(keyword)/") {
            return host
        }
        return "google.com"
    }

    /// Profile display names from `User Data/Local State`, keyed by directory name.
    public static func profileNames(localState data: Data) -> [String: String] {
        guard let root = ArcValues.json(data) as? [String: Any],
              let cache = (root["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else { return [:] }
        var names: [String: String] = [:]
        for (directory, value) in cache {
            if let name = ArcValues.text((value as? [String: Any])?["name"]) { names[directory] = name }
        }
        return names
    }

    /// The host of a search URL template such as `{google:baseURL}search?q={searchTerms}`.
    static func host(ofTemplate template: String) -> String? {
        var url = template.replacingOccurrences(of: "{google:baseURL}", with: "https://www.google.com/")
        // Drop the remaining {placeholders}; they never sit in the host.
        while let open = url.range(of: "{"), let close = url.range(of: "}", range: open.upperBound..<url.endIndex) {
            url.replaceSubrange(open.lowerBound..<close.upperBound, with: "")
        }
        guard let host = URL(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
