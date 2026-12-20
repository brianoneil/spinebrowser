#if os(macOS)
import AppKit
#else
import UIKit
#endif
import WebKit

/// The Web Inspector setting, applied to every page web view: tabs, both sides of a Pair, Glance
/// cards and Reader. Views register as they're made, so a flip reaches the live ones at once.
/// Extension contexts are not touched here.
@MainActor
enum WebInspector {
    /// Mirrors `BrowserSettings.allowsWebInspector`.
    private(set) static var isOn = false
    private static let pages = NSHashTable<PageWebView>.weakObjects()

    static var livePages: [PageWebView] { pages.allObjects }

    static func set(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        #if os(macOS)
        for controller in controllers.allObjects {
            if on {
                controller.add(Flag.shared, name: flagName)
            } else {
                controller.removeScriptMessageHandler(forName: flagName)
            }
        }
        if on {
            for page in livePages { enableExtras(page.configuration.preferences) }
            for preferences in seenPreferences.allObjects { enableExtras(preferences) }
        } else {
            for preferences in switchedOn.allObjects { preferences.setValue(false, forKey: extrasKey) }
            switchedOn.removeAllObjects()
        }
        #endif
        for page in livePages { page.inspectorSettingChanged() }
    }

    /// Called before a page view is made, with the configuration it is made from.
    fileprivate static func prepare(_ configuration: WKWebViewConfiguration) {
        #if os(macOS)
        let controller = configuration.userContentController
        if !controllers.contains(controller) {
            controllers.add(controller)
            controller.addUserScript(
                WKUserScript(source: optionClickScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            )
            if isOn { controller.add(Flag.shared, name: flagName) }
        }
        seenPreferences.add(configuration.preferences)
        if isOn { enableExtras(configuration.preferences) }
        #endif
    }

    fileprivate static func adopt(_ page: PageWebView) {
        pages.add(page)
        page.inspectorSettingChanged()
    }

    #if os(macOS)
    /// WebKit's identifier on its Inspect Element menu item.
    static let inspectItem = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierInspectElement")

    /// The WKPreferences KVC key that puts Inspect Element in WebKit's context menu.
    static let extrasKey = "developerExtrasEnabled"

    /// A message handler by this name exists only while the setting is on. Pages never post to
    /// it: its presence is the one thing a script can read synchronously, with no reload.
    static let flagName = "spineInspector"

    /// Content controllers that carry the script below.
    private static let controllers = NSHashTable<WKUserContentController>.weakObjects()
    /// Preferences of every configuration a page view was made from.
    private static let seenPreferences = NSHashTable<WKPreferences>.weakObjects()
    /// The ones this setting switched on, so off only undoes its own work.
    private static let switchedOn = NSHashTable<WKPreferences>.weakObjects()

    /// A right-clicked link becomes a Glance before WebKit's menu can open (see
    /// `WebEngine.contextScript`), and a page may cancel the menu too. With the setting on,
    /// ⌥-right-click stops the event at the window, ahead of both, so WebKit's menu opens.
    private static let optionClickScript = """
    (function () {
      addEventListener('contextmenu', function (event) {
        if (!event.altKey) return;
        var handlers = window.webkit && window.webkit.messageHandlers;
        if (!handlers || !handlers.\(flagName)) return;
        event.stopImmediatePropagation();
      }, true);
    })();
    """

    private static func enableExtras(_ preferences: WKPreferences) {
        guard preferences.takesValue(forKey: extrasKey),
              preferences.value(forKey: extrasKey) as? Bool != true else { return }
        preferences.setValue(true, forKey: extrasKey)
        switchedOn.add(preferences)
    }

    private final class Flag: NSObject, WKScriptMessageHandler {
        static let shared = Flag()
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {}
    }
    #endif
}

/// A page's web view: a tab's, a Glance card's or Reader's.
final class PageWebView: WKWebView {
    /// What WebKit gave the view before the setting touched it. Off puts it back.
    private var inspectableAtRest = false

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        WebInspector.prepare(configuration)
        super.init(frame: frame, configuration: configuration)
        inspectableAtRest = isInspectable
        WebInspector.adopt(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    fileprivate func inspectorSettingChanged() {
        isInspectable = WebInspector.isOn || inspectableAtRest
    }

    #if os(macOS)
    /// What a pane parents in place of the page. WebKit docks its inspector as the page's
    /// sibling, so in a view of the page's own the inspector goes wherever the page goes.
    /// The engine takes the page out of it when it lets the page go.
    let dock = NSView()

    /// The dock, with the page in it.
    func docked() -> NSView {
        if superview !== dock {
            removeFromSuperview()
            frame = dock.bounds
            autoresizingMask = [.width, .height]
            dock.addSubview(self)
        }
        return dock
    }

    /// Whether ⌥ was down on the click that is opening a menu. WebKit pops its menu up with an
    /// event of its own, so the modifier is kept from the click itself.
    private var optionClicked = false

    override func rightMouseDown(with event: NSEvent) {
        optionClicked = event.modifierFlags.contains(.option)
        super.rightMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        // ⌃-click is a right-click too.
        if event.modifierFlags.contains(.control) { optionClicked = event.modifierFlags.contains(.option) }
        super.mouseDown(with: event)
    }

    /// ⌥-right-click with the setting on: the menu is Inspect Element alone, on a link or off one.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        #if DEBUG
        let proposed = menu.items.map(InspectorProbe.describe)
        #endif
        if WebInspector.isOn, optionClicked, let inspect = menu.items.first(where: { $0.identifier == WebInspector.inspectItem }) {
            for item in menu.items where item !== inspect { menu.removeItem(item) }
        }
        #if DEBUG
        InspectorProbe.menuWillOpen(menu, proposed: proposed)
        #endif
    }
    #endif
}

#if os(macOS)
private extension NSObject {
    /// `setValue(_:forKey:)` raises on a key the object doesn't have. This asks first, by the
    /// setter names key-value coding itself looks for.
    func takesValue(forKey key: String) -> Bool {
        let name = key.prefix(1).uppercased() + key.dropFirst()
        return responds(to: NSSelectorFromString("set\(name):")) || responds(to: NSSelectorFromString("_set\(name):"))
    }
}
#endif
