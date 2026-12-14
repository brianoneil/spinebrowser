import Foundation

/// Shared rules for reading Arc's and Chromium's loosely typed JSON.
enum ArcValues {
    /// Arc writes Swift dictionaries as flat arrays: key, value, key, value.
    /// A trailing key with no value is dropped.
    static func pairs(_ value: Any?) -> [(key: Any, value: Any)] {
        guard let list = value as? [Any] else { return [] }
        var result: [(key: Any, value: Any)] = []
        var index = 0
        while index + 1 < list.count {
            result.append((list[index], list[index + 1]))
            index += 2
        }
        return result
    }

    /// A trimmed, non-empty string, or nil.
    static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func number(_ value: Any?) -> Double? {
        // JSON booleans arrive as NSNumber too; `is Bool` can't tell them from 0 and 1.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    /// The directory name a profile marker points at: `{"default": true}` is "Default",
    /// `{"custom": {"_0": {"directoryBasename": "Profile 1"}}}` is "Profile 1".
    static func profile(_ marker: Any?) -> String {
        let custom = (marker as? [String: Any])?["custom"] as? [String: Any]
        let inner = custom?["_0"] as? [String: Any]
        return text(inner?["directoryBasename"]) ?? defaultProfileDirectory
    }

    /// Parses JSON into Foundation values, or nil when the data isn't JSON.
    static func json(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Arc's own dates: seconds since 2001-01-01 UTC.
    static func arcDate(_ value: Any?) -> Date? {
        number(value).map { Date(timeIntervalSinceReferenceDate: $0) }
    }

    /// Seconds from 1601-01-01 (Chromium's epoch) to 1970-01-01.
    static let chromiumEpochOffset: Double = 11_644_473_600

    /// Chromium's times: microseconds since 1601-01-01 UTC. Zero and negatives mean "never".
    static func chromiumDate(_ microseconds: Int64) -> Date? {
        guard microseconds > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(microseconds) / 1_000_000 - chromiumEpochOffset)
    }
}

/// Which URLs an import keeps.
public enum ImportURL {
    /// Trims the URL and keeps it only if it's `http`, `https` or a `javascript:` bookmarklet.
    /// Everything else (`chrome://`, `arc://`, `about:`, `file:`, blank) comes back nil.
    public static func normalized(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = url.firstIndex(of: ":") else { return nil }
        let scheme = url[..<colon].lowercased()
        switch scheme {
        case "javascript":
            let body = url[url.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            return body.isEmpty ? nil : url
        case "http", "https":
            // Characters a URL can't hold, such as spaces, are percent-encoded.
            guard let parsed = URL(string: url, encodingInvalidCharacters: true),
                  parsed.host?.isEmpty == false else { return nil }
            return parsed.absoluteString
        default:
            return nil
        }
    }
}
