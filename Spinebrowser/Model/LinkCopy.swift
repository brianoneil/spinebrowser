import Foundation

/// What Copy Link puts on the clipboard: a page's address without its tracking parameters, and the
/// Markdown form of a link. Pure text in, text out: no UI and no pasteboard, so
/// Tools/LinkCopyCheck can build this file on its own.
enum LinkCopy {
    /// Query parameters that only say where a click came from. Compared whole, in lowercase.
    static let trackers: Set<String> = [
        // Ad clicks.
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "gad_source", "gad_campaignid",
        "msclkid", "yclid", "ysclid", "twclid", "ttclid", "li_fat_id", "irclickid", "rb_clickid",
        "wickedid", "epik",
        // Shares from an app.
        "igshid", "igsh", "mibextid", "ref_src",
        "fb_action_ids", "fb_action_types", "fb_ref", "fb_source",
        // Newsletters and marketing mail.
        "mc_cid", "mc_eid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking",
        "mkt_tok", "vero_id", "vero_conv", "oly_anon_id", "oly_enc_id", "_kx", "_ke", "__s",
        "ck_subscriber_id", "ml_subscriber", "ml_subscriber_hash", "dm_i", "_bta_tid", "_bta_c",
        // Analytics.
        "_ga", "_gl", "srsltid", "s_cid", "_openstat", "_branch_match_id",
        "pk_campaign", "pk_kwd", "pk_keyword", "pk_source", "pk_medium", "pk_content", "pk_cid",
    ]

    /// Families of tracking parameters, by how their names start: utm_source, mtm_campaign, hsa_cam.
    static let trackerPrefixes = ["utm_", "mtm_", "hsa_"]

    static func isTracker(_ name: String) -> Bool {
        let name = name.lowercased()
        return trackers.contains(name) || trackerPrefixes.contains { name.hasPrefix($0) }
    }

    /// The address with its tracking parameters taken out. Every other parameter stays as it was
    /// written, in its place, and so does the fragment. Only web addresses are touched.
    static func clean(_ url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return url }
        let text = url.absoluteString
        // The first # starts the fragment; the first ? before it starts the query.
        let hash = text.firstIndex(of: "#") ?? text.endIndex
        let head = text[..<hash]
        guard let mark = head.firstIndex(of: "?") else { return url }
        let pieces = head[head.index(after: mark)...].split(separator: "&", omittingEmptySubsequences: false)
        let kept = pieces.filter { piece in
            let name = piece.prefix { $0 != "=" }
            return !isTracker(name.removingPercentEncoding ?? String(name))
        }
        guard kept.count != pieces.count else { return url }
        let query = kept.allSatisfy(\.isEmpty) ? "" : "?" + kept.joined(separator: "&")
        return URL(string: head[..<mark] + query + text[hash...]) ?? url
    }

    /// `[title](address)`, written so it parses as one link: square brackets and backslashes in
    /// the title are escaped, and round brackets in the address are percent-encoded. A title with
    /// nothing in it gives way to the site's name.
    static func markdown(title: String, url: URL) -> String {
        let address = url.absoluteString
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
            .replacingOccurrences(of: " ", with: "%20")
        // A title is one line: a line break would end the link's text.
        var text = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if text.isEmpty {
            let host = url.host() ?? ""
            text = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        if text.isEmpty { text = address }
        text = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
        return "[\(text)](\(address))"
    }
}
