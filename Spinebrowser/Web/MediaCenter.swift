import Foundation
import Observation
#if os(iOS)
import UIKit
#endif
import WebKit
import os

/// What every tab is playing, which tabs are muted, and whose video is out in Picture in Picture.
/// Pages report through `MediaScript`; this keeps the reports by tab and frame and acts on them.
/// Nothing here is saved: a mute lasts until the tab closes or the app quits.
@MainActor
@Observable
final class MediaCenter {
    /// Each tab's media, every frame of its page together. A tab with nothing to play isn't here.
    private(set) var tabs: [UUID: TabMedia] = [:]
    private(set) var muted: Set<UUID> = []

    private struct Frame {
        var media: FrameMedia
        let info: WKFrameInfo
    }

    @ObservationIgnored private weak var library: Library?
    /// Reports by tab, then by document. A frame is known from its first report to its last.
    @ObservationIgnored private var frames: [UUID: [String: Frame]] = [:]
    /// Tabs on screen in any window, as of the last change.
    @ObservationIgnored private var shown: Set<UUID> = []
    /// Tabs whose video went to Picture in Picture because the tab left the screen.
    @ObservationIgnored private var sentOut: Set<UUID> = []
    /// Tabs just come back, whose video is on its way home. Picture in Picture may still have
    /// been starting when the tab came back, so the next report gets a second look.
    @ObservationIgnored private var comingHome: [UUID: Date] = [:]
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// The secret pages need to call the script's commands. New every launch.
    @ObservationIgnored let key = UUID().uuidString

    #if DEBUG
    private static let log = Logger(subsystem: "Spinebrowser", category: "Media")
    #endif

    init(library: Library) {
        self.library = library
    }

    // MARK: Reading

    func media(for tabID: UUID) -> TabMedia { tabs[tabID] ?? TabMedia() }
    func isMuted(_ tabID: UUID) -> Bool { muted.contains(tabID) }
    func mark(for tabID: UUID) -> SoundMark { MediaRules.mark(media(for: tabID), isMuted: isMuted(tabID)) }

    /// Whether this platform's WebKit can put a page's video in Picture in Picture at all. On the
    /// Mac it can't through public API: a Mac WKWebView leaves the preference that allows it off
    /// (`webkitSupportsPresentationMode('picture-in-picture')` answers false and
    /// `requestPictureInPicture()` rejects with NotSupportedError), and the public switch,
    /// `WKWebViewConfiguration.allowsPictureInPictureMediaPlayback`, exists on iPhone and iPad only.
    static let offersPictureInPicture: Bool = {
        #if os(macOS)
        return false
        #else
        return true
        #endif
    }()

    /// The Picture in Picture command has a video to act on.
    func canPicture(_ tabID: UUID) -> Bool {
        guard Self.offersPictureInPicture else { return false }
        let media = media(for: tabID)
        return media.hasVideo || media.inPictureInPicture
    }

    /// A tab that is playing, or whose video is out, keeps its page when idle tabs unload.
    func keepsPage(_ tabID: UUID) -> Bool { MediaRules.keepsPage(media(for: tabID)) }

    // MARK: Mute

    func setMuted(_ isMuted: Bool, for tabID: UUID) {
        guard muted.contains(tabID) != isMuted else { return }
        if isMuted { muted.insert(tabID) } else { muted.remove(tabID) }
        // Tabs that have closed since drop out here, so the set never outgrows the tabs.
        if let library { muted = muted.filter { library.tab(id: $0) != nil } }
        for frame in frames[tabID, default: [:]].values {
            run("mute", isMuted ? "true" : "false", in: frame.info, of: tabID)
        }
        note("mute \(isMuted)", tabID)
    }

    func toggleMute(_ tabID: UUID) { setMuted(!isMuted(tabID), for: tabID) }

    // MARK: Picture in Picture

    /// Sends the tab's main video to Picture in Picture, or brings it back.
    func togglePictureInPicture(_ tabID: UUID) {
        guard Self.offersPictureInPicture else { return }
        // The person took over: coming back to the tab no longer brings the video home.
        sentOut.remove(tabID)
        comingHome[tabID] = nil
        picture(tabID, on: nil)
    }

    private func picture(_ tabID: UUID, on: Bool?) {
        let candidates = frames[tabID, default: [:]].map { (id: $0.key, media: $0.value.media) }
        guard let id = MediaRules.pictureFrame(in: candidates), let frame = frames[tabID]?[id] else { return }
        if on != false, !frame.media.inPictureInPicture { keepInWindow(tabID) }
        run("picture", on.map { $0 ? "true" : "false" } ?? "null", in: frame.info, of: tabID)
        note("picture \(on.map(String.init) ?? "toggle")", tabID)
    }

    /// iOS starts Picture in Picture from a page that sits in a window, and a tab leaving the
    /// screen is about to lose its place in one. Its page waits behind the window's own content
    /// for the moment the start takes. The tab's host takes it back whenever the tab shows again.
    private func keepInWindow(_ tabID: UUID) {
        #if os(iOS)
        guard let view = library?.engine.loadedView(tabID) else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = view.window ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        // On screen and staying there: nothing to hold.
        if view.window != nil, shown.contains(tabID) { return }
        window.insertSubview(view, at: 0)
        Task { [weak view, weak window] in
            try? await Task.sleep(for: .seconds(2))
            if let view, let window, view.superview === window { view.removeFromSuperview() }
        }
        #endif
    }

    /// The tabs on screen changed. A tab that left with its video playing takes the video along;
    /// a tab that came back gets it home.
    func shownChanged(_ now: Set<UUID>) {
        let left = shown.subtracting(now)
        let arrived = now.subtracting(shown)
        shown = now
        let isEnabled = Self.offersPictureInPicture && library?.settings.takesVideoAlong ?? false
        for tabID in left {
            comingHome[tabID] = nil
            guard MediaRules.entersPictureInPicture(leaving: media(for: tabID), isEnabled: isEnabled, isStillShown: false)
            else { continue }
            sentOut.insert(tabID)
            picture(tabID, on: true)
        }
        for tabID in arrived where sentOut.remove(tabID) != nil {
            comingHome[tabID] = .now
            if media(for: tabID).inPictureInPicture { picture(tabID, on: false) }
        }
    }

    // MARK: Reports from pages

    /// A frame's report. The answer tells the frame whether its tab is muted, so media that
    /// starts later, and every page the tab goes to, starts silent.
    func received(_ body: Any, from info: WKFrameInfo, tabID: UUID?) -> [String: Any] {
        guard let tabID else { return ["muted": false] }
        if let report = body as? [String: Any], let id = report["id"] as? String {
            if report["gone"] as? Bool == true {
                frames[tabID]?[id] = nil
            } else {
                // The page's first word: whatever the tab showed before is gone.
                if report["fresh"] as? Bool == true { frames[tabID] = [:] }
                frames[tabID, default: [:]][id] = Frame(media: FrameMedia(report: report), info: info)
            }
            summarize(tabID)
        }
        return ["muted": muted.contains(tabID)]
    }

    /// The tab's page went away: closed, unloaded or rebuilt.
    func pageReleased(_ tabID: UUID) {
        frames[tabID] = nil
        sentOut.remove(tabID)
        comingHome[tabID] = nil
        summarize(tabID)
    }

    private func summarize(_ tabID: UUID) {
        let known = frames[tabID, default: [:]]
        if known.isEmpty { frames[tabID] = nil }
        let media = MediaRules.summary(of: known.values.map(\.media))
        let next: TabMedia? = media == TabMedia() ? nil : media
        if tabs[tabID] != next {
            tabs[tabID] = next
            note("state", tabID)
        }
        // Picture in Picture was still starting when the tab came back. It goes home now.
        if let since = comingHome[tabID] {
            if Date.now.timeIntervalSince(since) > 5 || !shown.contains(tabID) {
                comingHome[tabID] = nil
            } else if media.inPictureInPicture {
                picture(tabID, on: false)
            }
        }
        keepWatch()
    }

    // MARK: Looking again

    /// A frame can go without saying so: its process dies, or the page drops it mid-play. While
    /// any tab claims to be playing, each such frame is asked again every few seconds, and one
    /// that doesn't answer for the same document is forgotten.
    private func keepWatch() {
        let playing = tabs.values.contains { $0.isAudible || $0.inPictureInPicture }
        if !playing {
            watch?.cancel()
            watch = nil
        } else if watch == nil {
            watch = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    self?.lookAgain()
                }
            }
        }
    }

    private func lookAgain() {
        for (tabID, known) in frames {
            guard let view = library?.engine.loadedView(tabID) else {
                pageReleased(tabID)
                continue
            }
            for (id, frame) in known where frame.media.isAudible || frame.media.inPictureInPicture {
                view.evaluateJavaScript(MediaScript.call("state", key: key), in: frame.info, in: .page) { [weak self] result in
                    guard let self, self.frames[tabID]?[id] != nil else { return }
                    if case .success(let value) = result, let report = value as? [String: Any], report["id"] as? String == id {
                        self.frames[tabID]?[id]?.media = FrameMedia(report: report)
                    } else {
                        self.frames[tabID]?[id] = nil
                    }
                    self.summarize(tabID)
                }
            }
        }
    }

    private func run(_ command: String, _ argument: String, in frame: WKFrameInfo, of tabID: UUID) {
        guard let view = library?.engine.loadedView(tabID) else { return }
        // A call from the app counts as the person's own gesture, which Picture in Picture needs.
        view.evaluateJavaScript(MediaScript.call(command, argument, key: key), in: frame, in: .page) { _ in }
    }

    private func note(_ what: String, _ tabID: UUID) {
        #if DEBUG
        let media = media(for: tabID)
        let title = library?.tab(id: tabID)?.displayTitle ?? "?"
        let line = "\(what): \(title) media=\(media.hasMedia) audible=\(media.isAudible) video=\(media.hasVideo) "
            + "watching=\(media.isWatching) pip=\(media.inPictureInPicture) muted=\(isMuted(tabID)) mark=\(mark(for: tabID))"
        Self.log.notice("\(line, privacy: .public)")
        MediaDebug.record(line)
        #endif
    }
}

/// The content controller keeps its handlers alive, so it holds this instead of the engine.
private final class MediaMessageProxy: NSObject, WKScriptMessageHandlerWithReply {
    weak var engine: WebEngine?
    weak var center: MediaCenter?

    init(engine: WebEngine, center: MediaCenter) {
        self.engine = engine
        self.center = center
    }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        let reply = MainActor.assumeIsolated { () -> [String: Any]? in
            guard let engine, let center else { return nil }
            let tabID = message.webView.flatMap(engine.tabID(for:))
            return center.received(message.body, from: message.frameInfo, tabID: tabID)
        }
        replyHandler(reply, nil)
    }
}

extension WebEngine {
    /// Every page reports its sound and video, and may play video in Picture in Picture.
    func installMedia(in configuration: WKWebViewConfiguration, reportingTo center: MediaCenter) {
        #if os(iOS)
        configuration.allowsPictureInPictureMediaPlayback = true
        #endif
        configuration.userContentController.addUserScript(WKUserScript(
            source: MediaScript.source(key: center.key), injectionTime: .atDocumentStart, forMainFrameOnly: false
        ))
        configuration.userContentController.addScriptMessageHandler(
            MediaMessageProxy(engine: self, center: center), contentWorld: .page, name: MediaScript.handlerName
        )
    }
}

extension BrowserStore {
    var media: MediaCenter { library.media }
}

#if DEBUG
extension MediaCenter {
    func debugView(_ tabID: UUID) -> WKWebView? { library?.engine.loadedView(tabID) }
    /// The tab's frames that have reported: the page itself and any frame with media.
    func debugFrames(_ tabID: UUID) -> [WKFrameInfo] { frames[tabID, default: [:]].values.map(\.info) }
}
#endif
