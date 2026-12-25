#if DEBUG
#if os(macOS)
import AppKit
#endif
import WebKit
import os

/// Test-only: SPINE_STAGE's `inspector:` steps. They flip the Web Inspector setting, say what
/// each live page view ended up with, and right-click the focused page without a mouse to see
/// which menu WebKit proposes. Lines go to the unified log and to `tmp/spine-inspector-probe.log`
/// in the app's container.
///
/// - `inspector:on`, `inspector:off`: the setting.
/// - `inspector:log`: every live page view, with `isInspectable`, the developer-extras
///   preference and whether its page sees the ⌥-right-click flag.
/// - `inspector:menu:link`, `menu:page`, `menu:alt-link`, `menu:alt-page` (Mac): a right-click
///   on the focused page's first link, or on its `#plain` element, with or without ⌥. The menu
///   is logged, shows for a moment and goes away. `menu:pick-page` and the like pick its
///   Inspect Element item instead, as a click on it would.
/// - `inspector:pair`: opens or closes a Pair.
/// - `inspector:views` (Mac): where WebKit's inspector views sit, if any are open.
/// - `inspector:snap` (Mac): what parents each page on screen, and the focused page as WebKit
///   draws it, to `tmp/spine-inspector-snap.png`.
/// - `inspector:settings-end` (Mac): scrolls the open Settings sheet to its foot, where Developer is.
@MainActor
enum InspectorProbe {
    private static let log = Logger(subsystem: "Spinebrowser", category: "Inspector")
    private static let file = FileManager.default.temporaryDirectory.appendingPathComponent("spine-inspector-probe.log")

    static func run(_ store: BrowserStore, mode: String) async {
        switch mode {
        case "on", "off":
            store.updateSettings { $0.allowsWebInspector = mode == "on" }
            say("setting \(mode): saved \(store.settings.allowsWebInspector), applied \(WebInspector.isOn)")
        case "log":
            await logPages()
        case "pair":
            DebugFlags.toggleTestPair(store)
        default:
            #if os(macOS)
            if mode.hasPrefix("menu:") { await rightClick(String(mode.dropFirst(5)), store: store) }
            if mode == "views" { logInspectorViews() }
            if mode == "snap" { await snap(store) }
            if mode == "settings-end" { scrollSettingsToEnd() }
            #endif
        }
    }

    private static func say(_ line: String) {
        log.notice("\(line, privacy: .public)")
        let stamped = line + "\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(stamped.utf8))
            try? handle.close()
        } else {
            try? Data(stamped.utf8).write(to: file)
        }
    }

    private static func logPages() async {
        let pages = WebInspector.livePages.sorted { ($0.url?.absoluteString ?? "") < ($1.url?.absoluteString ?? "") }
        say("pages: \(pages.count), setting \(WebInspector.isOn)")
        for page in pages {
            var line = "  \(page.url?.absoluteString ?? "no address") inspectable=\(page.isInspectable)"
            #if os(macOS)
            let extras = page.configuration.preferences.value(forKey: WebInspector.extrasKey) as? Bool
            let flag = try? await page.evaluateJavaScript(
                "typeof (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(WebInspector.flagName))"
            ) as? String
            line += " extras=\(extras.map(String.init) ?? "?") flag=\(flag ?? "?")"
            #endif
            say(line)
        }
    }

    #if os(macOS)
    /// Set while a probe waits for WebKit's menu.
    private static var awaitingMenu = false
    private static var sawMenu = false
    private static var picksInspect = false

    static func describe(_ item: NSMenuItem) -> String {
        if item.isSeparatorItem { return "—" }
        return "\(item.title) [\(item.identifier?.rawValue ?? "no id")]"
    }

    /// Called from `PageWebView.willOpenMenu`, after the menu is trimmed.
    static func menuWillOpen(_ menu: NSMenu, proposed: [String]) {
        guard awaitingMenu else { return }
        sawMenu = true
        say("  WebKit proposed: \(proposed.joined(separator: " · "))")
        say("  menu as shown:   \(menu.items.map(describe).joined(separator: " · "))")
        // The menu opens for a third of a second, then goes away, or has Inspect Element picked.
        // Emptying it instead would leave WebKit waiting on a menu that never closed.
        let picks = picksInspect
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            let index = menu.items.firstIndex { $0.identifier == WebInspector.inspectItem }
            if picks, let index {
                menu.performActionForItem(at: index)
                say("  picked Inspect Element")
            }
            menu.cancelTrackingWithoutAnimation()
        }
    }

    private static func rightClick(_ what: String, store: BrowserStore) async {
        picksInspect = what.hasPrefix("pick-")
        let click = picksInspect ? String(what.dropFirst(5)) : what
        let option = click.hasPrefix("alt-")
        let target = option ? String(click.dropFirst(4)) : click
        let selector = target == "link" ? "a[href^=\"http\"]" : "#plain"
        say("right-click \(what), setting \(WebInspector.isOn)")
        guard let tabID = store.focusedPane.tabID, let view = store.engine.loadedView(tabID), let window = view.window else {
            return say("  no focused page in a window")
        }
        let script = """
        (function () {
          var e = document.querySelector('\(selector)');
          if (!e) return null;
          var r = e.getBoundingClientRect();
          return [r.left + r.width / 2, r.top + r.height / 2];
        })()
        """
        guard let found = try? await view.evaluateJavaScript(script) as? [Double], found.count == 2 else {
            return say("  nothing matches \(selector)")
        }
        let inView = NSPoint(x: found[0], y: view.isFlipped ? found[1] : view.bounds.height - found[1])
        let inWindow = view.convert(inView, to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: inWindow, modifierFlags: option ? .option : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )
        }
        guard let down = event(.rightMouseDown), let up = event(.rightMouseUp) else { return say("  no event") }
        let hadGlance = store.glance != nil
        awaitingMenu = true
        sawMenu = false
        view.rightMouseDown(with: down)
        view.rightMouseUp(with: up)
        try? await Task.sleep(for: .seconds(1.5))
        awaitingMenu = false
        if !sawMenu { say("  no menu from WebKit") }
        say("  Glance \(store.glance != nil ? (hadGlance ? "already open" : "opened") : "not open")")
        if picksInspect {
            try? await Task.sleep(for: .seconds(2))
            logInspectorViews()
        }
    }

    private static func snap(_ store: BrowserStore) async {
        for page in WebInspector.livePages where store.shownTabIDs.contains(where: { store.engine.loadedView($0) === page }) {
            let host = page.superview.map { "\(String(describing: type(of: $0))) \(Int($0.frame.width))×\(Int($0.frame.height))" } ?? "nothing"
            let pane = page.superview?.superview.map { "\(String(describing: type(of: $0))) \(Int($0.frame.width))×\(Int($0.frame.height))" } ?? "nothing"
            say("snap: \(page.url?.host() ?? "?") \(Int(page.frame.width))×\(Int(page.frame.height)) in \(host) in \(pane), \(page.window == nil ? "OFF SCREEN" : "in the window")")
        }
        guard let tabID = store.focusedPane.tabID, let view = store.engine.loadedView(tabID) else { return say("  no focused page") }
        guard let image = try? await view.takeSnapshot(configuration: nil), let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return say("  no snapshot") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("spine-inspector-snap.png")
        try? png.write(to: file)
        say("  wrote \(Int(image.size.width))×\(Int(image.size.height))")
    }

    private static func scrollSettingsToEnd() {
        func scrollViews(in view: NSView?) -> [NSScrollView] {
            guard let view else { return [] }
            return ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
        }
        for window in NSApp.windows where window.isVisible && window.sheetParent != nil {
            for scroll in scrollViews(in: window.contentView) {
                guard let document = scroll.documentView else { continue }
                let end = max(0, document.frame.height - scroll.contentView.bounds.height)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? end : 0))
                scroll.reflectScrolledClipView(scroll.contentView)
                say("settings scrolled: \(Int(document.frame.height)) tall, to \(Int(end))")
            }
        }
    }

    /// WebKit's inspector is a web view of its own: docked beside the page, or in a window of its own.
    private static func logInspectorViews() {
        for window in NSApp.windows where window.isVisible {
            let found = inspectorViews(in: window.contentView?.superview ?? window.contentView)
            say("  window \"\(window.title)\" \(Int(window.frame.width))×\(Int(window.frame.height)): inspector views \(found.isEmpty ? "none" : found.joined(separator: ", "))")
        }
    }

    private static func inspectorViews(in view: NSView?) -> [String] {
        guard let view else { return [] }
        let name = String(describing: type(of: view))
        var own: [String] = []
        if name.contains("Inspector") {
            let siblings = view.superview?.subviews.filter { $0 !== view }.map {
                "\(String(describing: type(of: $0))) \(Int($0.frame.width))×\(Int($0.frame.height)) \(($0 as? WKWebView)?.url?.absoluteString ?? "")"
            } ?? []
            own = ["\(name) \(Int(view.frame.width))×\(Int(view.frame.height)) beside [\(siblings.joined(separator: "; "))]"]
        }
        return own + view.subviews.flatMap { inspectorViews(in: $0) }
    }
    #endif
}
#endif
