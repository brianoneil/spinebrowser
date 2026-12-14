import Foundation

/// A kept tab whose address is a `javascript:` URL. It's a script to run on the page in front,
/// not a page, so it never opens as a tab, never gets a web view and never counts as a visit.
enum Bookmarklet {
    static let scheme = "javascript"
    /// What one is called until it has a name of its own.
    static let untitled = "Bookmarklet"

    static func isScript(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == scheme
    }

    /// Typed or pasted text that starts as a script address. Browsers don't run these from the
    /// address bar, because people get tricked into pasting them, and neither does Spine.
    static func isScriptText(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix(scheme + ":")
    }

    /// The script behind a `javascript:` address, percent-decoded. Nil when it isn't one, or holds nothing to run.
    static func script(from url: URL) -> String? {
        guard isScript(url) else { return nil }
        let raw = String(url.absoluteString.dropFirst(scheme.count + 1))
        // A script with a bare "%" in it ("50%") isn't valid percent-encoding. Run it as written.
        let script = raw.removingPercentEncoding ?? raw
        return script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : script
    }

    /// The address that holds a script, for code that has the script and not a link (the Arc import).
    static func url(forScript script: String) -> URL? {
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let encoded = script.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: scheme + ":" + encoded)
    }
}

extension BrowserTab {
    /// A script kept in Essentials or Pinned: tapping it runs it on the page in the focused window.
    var isBookmarklet: Bool { Bookmarklet.isScript(url) }

    /// What VoiceOver reads for the tab's row or icon.
    var accessibleName: String { isBookmarklet ? "\(displayTitle), bookmarklet" : displayTitle }
}
