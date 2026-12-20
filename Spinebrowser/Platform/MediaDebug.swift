#if DEBUG
import Foundation
import WebKit

/// Test-only: SPINE_STAGE steps that drive sound, mute and Picture in Picture without a pointer,
/// and a log of what each tab reports. The log is `spine-media.log` in the app's temporary folder.
///
/// Steps (a tab is named by its title, its host or the last part of its address):
/// - media-open:<address>: a new tab at the address.
/// - media-js:<tab>><script>: runs the script in every frame of the tab that has media, as a gesture.
/// - media-play:<tab>, media-pause:<tab>: every audio and video element in the tab.
/// - media-mute:<tab>, media-unmute:<tab>, media-pip:<tab>: what the menu items do.
/// - media-pair:<tab>: opens the tab beside the focused one.
/// - media-select:<tab>: shows the tab, as a click on its row does.
/// - media-essential:<tab>, media-pin:<tab>: moves the tab to Essentials or Pinned.
/// - media-along:on or off: the "Take video with you" setting.
/// - media-dump:<label>: every tab's state and every media element's own, into the log.
@MainActor
enum MediaDebug {
    static let logURL = FileManager.default.temporaryDirectory.appending(path: "spine-media.log")
    private static let started = Date.now

    static func record(_ line: String) {
        let stamp = String(format: "%7.2f", Date.now.timeIntervalSince(started))
        let data = Data("\(stamp)  \(line)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logURL)
        }
    }

    static func step(_ name: String, _ argument: String, _ store: BrowserStore) async {
        let media = store.media
        func tab(_ name: String) -> BrowserTab? {
            store.tabs.first { tab in
                let url = store.currentURL(for: tab)
                return tab.title == name || tab.displayTitle == name || url?.host() == name || url?.lastPathComponent == name
            }
        }
        switch name {
        case "media-open":
            if let url = URL(string: argument) { store.newTab(url: url) }
        case "media-js":
            let parts = argument.split(separator: ">", maxSplits: 1).map(String.init)
            if parts.count == 2, let tab = tab(parts[0]) {
                let results = await media.debugEvaluate(parts[1], in: tab.id)
                record("js \(parts[0]): \(results)")
            }
        case "media-play", "media-pause":
            guard let tab = tab(argument) else { return record("\(name): no tab \(argument)") }
            let verb = name == "media-play" ? "play" : "pause"
            let script = "Array.from(document.querySelectorAll('audio,video')).map(function (el) { el.\(verb)(); return el.tagName; }).join(',')"
            record("\(verb) \(argument): \(await media.debugEvaluate(script, in: tab.id))")
        case "media-mute": if let tab = tab(argument) { media.setMuted(true, for: tab.id) }
        case "media-unmute": if let tab = tab(argument) { media.setMuted(false, for: tab.id) }
        case "media-pip": if let tab = tab(argument) { media.togglePictureInPicture(tab.id) }
        case "media-pair": if let tab = tab(argument) { store.openPair(with: tab.id) }
        case "media-select": if let tab = tab(argument) { store.select(tab.id) }
        case "media-essential": if let tab = tab(argument) { store.setTier(.essential, for: tab.id) }
        case "media-pin": if let tab = tab(argument) { store.setTier(.pinned, for: tab.id) }
        case "media-along": store.updateSettings { $0.takesVideoAlong = argument != "off" }
        case "media-dump":
            record("--- dump \(argument): shown \(store.shownTabIDs.compactMap { store.tab(id: $0)?.displayTitle })")
            for tab in store.tabs where store.engine.loadedView(tab.id) != nil {
                let state = media.media(for: tab.id)
                record("tab \(tab.displayTitle): mark=\(media.mark(for: tab.id)) muted=\(media.isMuted(tab.id)) \(state)")
                for line in await media.debugElements(in: tab.id) { record("    \(line)") }
            }
            record("--- end \(argument)")
        default:
            break
        }
    }
}

extension MediaCenter {
    /// Runs a script in every frame of the tab that has reported, and gathers what each returns.
    func debugEvaluate(_ script: String, in tabID: UUID) async -> [String] {
        guard let view = debugView(tabID) else { return ["no page"] }
        var results: [String] = []
        for info in debugFrames(tabID) {
            let result: String = await withCheckedContinuation { done in
                view.evaluateJavaScript(script, in: info, in: .page) { result in
                    switch result {
                    case .success(let value): done.resume(returning: "\(value)")
                    case .failure(let error): done.resume(returning: "error: \(error.localizedDescription)")
                    }
                }
            }
            results.append(result)
        }
        return results
    }

    /// Each media element's own state, read in the page: what is really muted, playing, in
    /// Picture in Picture.
    func debugElements(in tabID: UUID) async -> [String] {
        guard let view = debugView(tabID) else { return [] }
        var lines: [String] = []
        for info in debugFrames(tabID) {
            let found: [[String: Any]] = await withCheckedContinuation { done in
                view.evaluateJavaScript(MediaScript.call("elements", key: key), in: info, in: .page) { result in
                    if case .success(let value) = result { done.resume(returning: value as? [[String: Any]] ?? []) }
                    else { done.resume(returning: []) }
                }
            }
            for element in found {
                let fields = element.keys.sorted().map { key -> String in
                    let value = element[key] ?? ""
                    // An address in full drowns the line; its last part says which clip.
                    if key == "src", let text = value as? String { return "src=\(text.split(separator: "/").last.map(String.init) ?? "")" }
                    return "\(key)=\(value)"
                }.joined(separator: " ")
                lines.append("\(info.isMainFrame ? "page" : "frame") \(fields)")
            }
        }
        return lines
    }
}
#endif
