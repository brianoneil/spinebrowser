import Foundation

/// Reads `StorableArchiveItems.json`: the tabs Arc archived, by its timer or by hand.
public enum ArcArchiveReader {
    /// Returns nil when the data isn't a JSON object.
    public static func read(_ data: Data) -> ImportPart<[ImportArchivedTab]>? {
        guard let root = ArcValues.json(data) as? [String: Any] else { return nil }
        var tabs: [ImportArchivedTab] = []
        var skipped = 0
        for (_, value) in ArcValues.pairs(root["items"]) {
            guard let entry = value as? [String: Any],
                  let item = entry["sidebarItem"] as? [String: Any],
                  let id = ArcValues.text(item["id"]),
                  let tab = (item["data"] as? [String: Any])?["tab"] as? [String: Any],
                  let raw = tab["savedURL"] as? String else {
                skipped += 1
                continue
            }
            guard let url = ImportURL.normalized(raw) else { continue }
            let source = entry["source"] as? [String: Any]
            let space = source?["space"] as? [String: Any]
            tabs.append(ImportArchivedTab(
                id: id,
                url: url,
                title: ArcValues.text(tab["savedTitle"]),
                customName: ArcValues.text(item["title"]),
                archivedAt: ArcValues.arcDate(entry["archivedAt"]),
                spaceID: ArcValues.text(space?["_0"]),
                reason: (entry["reason"] as? String).flatMap(ImportArchiveReason.init(rawValue:))
            ))
        }
        return ImportPart(tabs, skipped: skipped)
    }
}

/// Reads `StorableLinkRouting.json`: Air Traffic Control rules.
///
/// Only rules that match on URL text become `ImportLinkRule`s. A rule keyed on the app
/// a link came from, or on anything else Spine can't express, is counted as skipped.
public enum ArcLinkRoutingReader {
    /// Returns nil when the data isn't a JSON object.
    public static func read(_ data: Data) -> ImportPart<[ImportLinkRule]>? {
        guard let root = ArcValues.json(data) as? [String: Any] else { return nil }
        var rules: [ImportLinkRule] = []
        var skipped = 0
        for value in root["rules"] as? [Any] ?? [] {
            guard let rule = value as? [String: Any],
                  let destination = destination(rule["destination"]) else {
                skipped += 1
                continue
            }
            let ruleID = ArcValues.text(rule["id"]) ?? "rule-\(rules.count + 1)"
            var matched = false
            for component in rule["sourceComponents"] as? [Any] ?? [] {
                let component = component as? [String: Any]
                let type = component?["componentType"] as? [String: Any]
                guard let match = type?["urlMatch"] as? [String: Any],
                      (match["_0"] as? [String: Any])?["contains"] != nil,
                      let text = ArcValues.text(match["_1"]) else { continue }
                let id = matched ? "\(ruleID)/\(ArcValues.text(component?["id"]) ?? text)" : ruleID
                rules.append(ImportLinkRule(id: id, match: text, destination: destination))
                matched = true
            }
            if !matched { skipped += 1 }
        }
        return ImportPart(rules, skipped: skipped)
    }

    /// `{"space": {"_0": {"mostRecent": {}}}}`, `{"space": {"_0": {"specific": {"_0": id}}}}`,
    /// `{"littleArc": …}`.
    static func destination(_ value: Any?) -> ImportLinkDestination? {
        guard let value = value as? [String: Any] else { return nil }
        if value["littleArc"] != nil { return .littleArc }
        guard let space = value["space"] as? [String: Any] else { return nil }
        let target = space["_0"]
        if let id = ArcValues.text(target) { return .space(id) }
        guard let target = target as? [String: Any] else { return nil }
        if target["mostRecent"] != nil { return .mostRecentSpace }
        for (_, inner) in target {
            if let id = ArcValues.text((inner as? [String: Any])?["_0"]) ?? ArcValues.text(inner) {
                return .space(id)
            }
        }
        return nil
    }
}
