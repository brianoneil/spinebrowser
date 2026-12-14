import Foundation

/// "Links containing `match` open in this Space." Arc calls these Air Traffic Control rules.
/// Rules stay on the device that made them; sync doesn't carry them.
struct LinkRule: Identifiable, Codable, Equatable {
    var id = UUID()
    /// Plain text, looked for without regard to case in the link's host plus path:
    /// `meet.google.com` and `github.com/acme` both work.
    var match: String
    var spaceID: UUID
}

enum LinkRouting {
    /// What a rule is held against: the link's host and path, lowercased. The scheme, query
    /// and fragment never count.
    static func haystack(for url: URL) -> String? {
        guard let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return nil }
        let path = url.path(percentEncoded: false).lowercased()
        return host + path
    }

    /// What was typed or pasted, as a rule would hold it: trimmed, and without a scheme in front,
    /// since a pasted address brings one.
    static func cleaned(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count))
            break
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text for a rule that sends a whole site: its host, without a leading `www.` so the
    /// bare domain matches too.
    static func ruleText(forHost host: String) -> String {
        let host = host.lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The first rule, in list order, whose text the link contains.
    static func rule(for url: URL, in rules: [LinkRule]) -> LinkRule? {
        guard let haystack = haystack(for: url) else { return nil }
        return rules.first { rule in
            let needle = rule.match.lowercased()
            return !needle.isEmpty && haystack.contains(needle)
        }
    }
}

extension Library {
    /// The Space a link from another app belongs in, or nil when no rule names one.
    /// A rule whose Space is gone doesn't count.
    func space(forIncoming url: URL) -> UUID? {
        LinkRouting.rule(for: url, in: linkRules.filter { space(id: $0.spaceID) != nil })?.spaceID
    }

    /// Whether some rule already sends this site's links, on any path.
    func linkRulesCover(host: String) -> Bool {
        guard let url = URL(string: "https://\(host)") else { return false }
        return LinkRouting.rule(for: url, in: linkRules) != nil
    }
}
