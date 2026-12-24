#if os(macOS)
import AppKit
import CoreLocation
import WebKit

/// Location for pages on the Mac, on public API alone. WebKit asks the UI delegate, which asks
/// the person here; `GeolocationScript` then collects positions for the origins they allowed.
@MainActor
final class WebGeolocation: NSObject {
    static let shared = WebGeolocation()

    /// An origin asking, and the page it sits in. A yes to a frame counts only inside that page.
    private struct Asker: Hashable {
        var page: String
        var origin: String
    }

    /// What each live page view has been allowed. It goes with the view, so nothing is stored.
    private let allowed = NSMapTable<WKWebView, NSMutableSet>.weakToStrongObjects()
    private var asking: [ObjectIdentifier: [Asker: Task<Bool, Never>]] = [:]

    private let manager = CLLocationManager()
    /// Kept from Core Location's callback, since reading it from the manager asks the system each time.
    private var systemStatus = CLAuthorizationStatus.notDetermined
    private var isRunning = false
    private var waiting = 0
    private var latest: CLLocation?
    private var sequence = 0
    private var idle: Task<Void, Never>?

    /// Long enough that a page asks rarely, short enough that a closed one soon stops the source.
    private static let hold: Duration = .seconds(10)

    #if DEBUG || LOCATION_CHECK
    /// Test-only stand-ins for the person's answer and for the Mac's location.
    var answerForTesting: ((_ origin: String) -> Bool)?
    var usesTestLocation = false
    #endif

    private override init() {
        super.init()
        manager.delegate = self
        systemStatus = manager.authorizationStatus
    }

    func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(
            source: GeolocationScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: false
        ))
        controller.addScriptMessageHandler(self, contentWorld: .page, name: GeolocationScript.handlerName)
    }

    // MARK: Permission

    /// WebKit's question, already past its own rules on secure pages and frames. The origin WebKit
    /// hands the delegate is the top page's even when a frame asks, so this goes by the frame's own.
    func decide(_ frame: WKFrameInfo, in webView: WKWebView) async -> WKPermissionDecision {
        guard let asker = Self.asker(frame, in: webView) else { return .deny }
        if isAllowed(asker, in: webView), !isRefusedBySystem { return .grant }
        let view = ObjectIdentifier(webView)
        // Several requests at once from one page are one question.
        if let running = asking[view]?[asker] { return await running.value ? .grant : .deny }
        let host = frame.securityOrigin.host
        let pageHost = frame.isMainFrame ? nil : webView.url?.host()
        let task = Task { [weak webView] in
            await self.ask(host: host, inside: pageHost, webView: { webView })
        }
        asking[view, default: [:]][asker] = task
        let yes = await task.value
        asking[view]?[asker] = nil
        if asking[view]?.isEmpty == true { asking[view] = nil }
        guard yes else { return .deny }
        let set = allowed.object(forKey: webView) ?? NSMutableSet()
        set.add(asker)
        allowed.setObject(set, forKey: webView)
        return .grant
    }

    private static func asker(_ frame: WKFrameInfo, in webView: WKWebView) -> Asker? {
        let origin = frame.securityOrigin
        guard ["http", "https"].contains(origin.protocol), !origin.host.isEmpty else { return nil }
        let name = "\(origin.protocol)://\(origin.host):\(origin.port)"
        if frame.isMainFrame { return Asker(page: name, origin: name) }
        guard let page = webView.url, let host = page.host() else { return nil }
        return Asker(page: "\(page.scheme ?? "")://\(host):\(page.port ?? 0)", origin: name)
    }

    private func isAllowed(_ asker: Asker, in webView: WKWebView) -> Bool {
        allowed.object(forKey: webView)?.contains(asker) ?? false
    }

    private func ask(host: String, inside pageHost: String?, webView: () -> WKWebView?) async -> Bool {
        #if DEBUG || LOCATION_CHECK
        if let answerForTesting { return answerForTesting(host) }
        #endif
        // A tab opened in the background asks once you get to it.
        while webView()?.window == nil {
            guard webView() != nil else { return false }
            try? await Task.sleep(for: .milliseconds(300))
        }
        guard let window = webView()?.window else { return false }
        let alert = NSAlert()
        alert.messageText = "\(host) wants to use your location"
        if let pageHost, pageHost != host { alert.informativeText = "It's part of the page at \(pageHost)." }
        // Return doesn't allow: a page can ask while you're typing.
        alert.addButton(withTitle: "Allow").keyEquivalent = ""
        alert.addButton(withTitle: "Don't Allow").keyEquivalent = "\u{1b}"
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return false }

        if systemStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
            while systemStatus == .notDetermined {
                guard webView() != nil else { return false }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        guard isRefusedBySystem else { return true }
        if let window = webView()?.window { await Self.explainSystemSetting(over: window) }
        return false
    }

    /// You said yes to the site, but macOS says no to Spine.
    private static func explainSystemSetting(over window: NSWindow) async {
        let alert = NSAlert()
        alert.messageText = "Location is off for Spine"
        alert.informativeText = "Turn it on in System Settings, under Privacy & Security. Then reload the page."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") else { return }
        NSWorkspace.shared.open(url)
    }

    private var isRefusedBySystem: Bool {
        #if DEBUG || LOCATION_CHECK
        if usesTestLocation { return false }
        #endif
        return [.denied, .restricted].contains(systemStatus)
    }

    // MARK: Positions

    private func start(highAccuracy: Bool) {
        idle?.cancel()
        // Any page wanting precision gets it until the source next stops.
        if highAccuracy || !isRunning {
            manager.desiredAccuracy = highAccuracy ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
        }
        guard !isRunning else { return }
        isRunning = true
        #if DEBUG || LOCATION_CHECK
        if usesTestLocation { return }
        #endif
        manager.startUpdatingLocation()
    }

    /// Stops the source shortly after the last page stops asking. A watch asks again at once.
    private func stopWhenIdle() {
        guard waiting == 0 else { return }
        idle?.cancel()
        idle = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, waiting == 0 else { return }
            manager.stopUpdatingLocation()
            isRunning = false
            latest = nil
        }
    }

    func received(_ location: CLLocation) {
        guard isRunning else { return }
        latest = location
        sequence += 1
    }

    /// The first position newer than the one the page has. While the source runs, its last
    /// position is still where you are, so a page asking for the first time gets it at once.
    private func next(after: Int, highAccuracy: Bool) async -> [String: Any]? {
        start(highAccuracy: highAccuracy)
        waiting += 1
        defer { waiting -= 1; stopWhenIdle() }
        let deadline = ContinuousClock.now + Self.hold
        while ContinuousClock.now < deadline {
            if isRefusedBySystem { return ["error": 1] }
            if let latest, sequence > after { return Self.fix(latest, sequence: sequence) }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return nil
    }

    private static func fix(_ location: CLLocation, sequence: Int) -> [String: Any] {
        func known(_ value: Double, _ isKnown: Bool) -> Any { isKnown ? value : NSNull() }
        return [
            "sequence": sequence,
            "latitude": location.coordinate.latitude, "longitude": location.coordinate.longitude,
            "accuracy": location.horizontalAccuracy,
            "altitude": known(location.altitude, location.verticalAccuracy > 0),
            "altitudeAccuracy": known(location.verticalAccuracy, location.verticalAccuracy > 0),
            "heading": known(location.course, location.course >= 0),
            "speed": known(location.speed, location.speed >= 0),
            "timestamp": (location.timestamp.timeIntervalSince1970 * 1000).rounded(),
        ]
    }
}

extension WebGeolocation: WKScriptMessageHandlerWithReply {
    /// Any script on the page can send these, so every one is checked against what was allowed.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let webView = message.webView,
              let asker = Self.asker(message.frameInfo, in: webView)
        else { return (["error": 1], nil) }
        switch body["kind"] as? String {
        case "ready":
            let deadline = ContinuousClock.now + Self.hold
            while ContinuousClock.now < deadline {
                if isAllowed(asker, in: webView) { return (["ready": true], nil) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return (nil, nil)
        case "next":
            guard isAllowed(asker, in: webView) else { return (["error": 1], nil) }
            return (await next(after: body["after"] as? Int ?? 0, highAccuracy: body["high"] as? Bool ?? false), nil)
        default:
            return (["error": 1], nil)
        }
    }
}

extension WebGeolocation: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        systemStatus = manager.authorizationStatus
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Core Location can open with a position from long ago. A current one follows.
        guard let location = locations.last, location.horizontalAccuracy >= 0,
              location.timestamp.timeIntervalSinceNow > -300 else { return }
        received(location)
    }

    /// Core Location keeps trying after an error, and a refusal shows in its authorization status.
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
#endif
