#if DEBUG
import Foundation
import WebKit
import os
#if os(macOS)
import AppKit
#endif

/// Test-only: SPINE_STAGE steps for private windows, and a check that a closed one is really gone.
/// Results go to standard error and the log (subsystem Spinebrowser, category Private).
///
/// - private-open: opens a private window, as ⇧⌘N does.
/// - private-close: closes the newest private window.
/// - private:<step>: runs a step in the newest private window. Steps: go:<address>, tab:<address>,
///   select:<title>, spine:<state>, pair, reader, bar, close-tab, reopen, glance:<address>,
///   keep-glance, pin, archive, incoming:<address>, eval:<JavaScript>.
/// - go:<address>, eval:<JavaScript>: the same in the window the script runs in.
/// - cross-drop:<address>: a tab dragged out of the private window and dropped on this window's Pinned.
/// - private-report: what's open, and whether closed private windows have been released.
/// - command:<id>: runs the command-bar command with that id, found by typing "private window".
/// - toggle-blocking: flips tracker blocking, to see a setting reach both kinds of window.
/// - window-state: what this window shows, to compare before a private window covers it and after.
/// - Mac only: menu:<title> picks that item from the File menu, menu-report lists the File menu,
///   close-window:<title> closes the window with that title as its close button would, windows
///   lists the windows on screen, quit-app quits as ⌘Q does.
@MainActor
enum PrivateDebug {
    private static let log = Logger(subsystem: "Spinebrowser", category: "Private")

    /// SPINE_PRIVATE_INPLACE=1 makes a private window take the ordinary window's place, as it
    /// does on iPhone, so the Mac build can run that path.
    static let forcesInPlace = ProcessInfo.processInfo.environment["SPINE_PRIVATE_INPLACE"] == "1"
        || UserDefaults.standard.string(forKey: "SPINE_PRIVATE_INPLACE") == "1"
    private static var staged: Set<UUID> = []
    private static var ended: [Ended] = []

    private struct Ended {
        let id: UUID
        weak var library: Library?
        weak var store: BrowserStore?
        weak var engine: WebEngine?
        weak var dataStore: WKWebsiteDataStore?
    }

    private static func say(_ text: String) {
        // Standard error: unbuffered, so lines land in a redirected log as they happen.
        FileHandle.standardError.write(Data("[private] \(text)\n".utf8))
        log.notice("\(text, privacy: .public)")
    }

    /// The stage script runs once, in the ordinary window it was written for: not again in a
    /// private window, and not again when the ordinary window comes back from behind one.
    static func stagesOnce(_ store: BrowserStore) -> Bool {
        !store.isPrivate && staged.insert(store.id).inserted
    }

    /// Keeps only weak references to what a closed private window held, to see that it's released.
    static func ended(_ session: PrivateSession) {
        ended.append(Ended(
            id: session.id, library: session.library, store: session.store, engine: session.library.engine,
            dataStore: session.library.engine.dataStore(for: nil)
        ))
    }

    static func step(_ name: String, _ argument: String, in store: BrowserStore) async {
        let ordinary = store.ordinaryLibrary
        switch name {
        case "private-open":
            store.openPrivateWindow()
            try? await Task.sleep(for: .milliseconds(900))
            ordinary.privateSessions.last?.store.isCommandBarOpen = false
            say("opened: \(ordinary.privateSessions.count) private window(s)")
        case "private-close":
            guard let session = ordinary.privateSessions.last else { return say("close: no private window") }
            ordinary.endPrivateSession(session.id)
            say("closed: \(ordinary.privateSessions.count) private window(s) left")
        case "private":
            guard let session = ordinary.privateSessions.last else { return say("no private window for \(argument)") }
            let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
            if parts[0] == "command" || parts[0] == "toggle-blocking" {
                await step(parts[0], parts.count > 1 ? parts[1] : "", in: session.store)
            } else {
                await run(parts[0], parts.count > 1 ? parts[1] : "", in: session.store, label: "private")
            }
        case "go", "eval":
            await run(name, argument, in: store, label: "ordinary")
        case "cross-drop":
            guard let session = ordinary.privateSessions.last, let tab = session.store.focusedTab,
                  let url = URL(string: argument) else { return say("cross-drop: nothing to drag") }
            let before = store.tabs.count
            session.store.beginDrag(.tab(tab.id))
            say("cross-drop: ordinary window refuses drops: \(store.refusesDrop)")
            store.drop(url, keepingAs: .pinned)
            session.store.endDrag(.tab(tab.id))
            // The drag's end can beat the drop to it. The drop is still refused.
            store.drop(url, keepingAs: .pinned)
            say("cross-drop: ordinary tabs \(before) -> \(store.tabs.count)")
        case "private-report":
            report(ordinary)
        case "toggle-blocking":
            // A setting changed from either kind of window lands in the ordinary library and every private one.
            store.updateSettings { $0.blocksTrackers.toggle() }
            say("toggle-blocking from \(store.isPrivate ? "private" : "ordinary") window: ordinary \(ordinary.settings.blocksTrackers), "
                + "private \(ordinary.privateSessions.map(\.library.settings.blocksTrackers))")
        case "window-state":
            // What the ordinary window shows, to compare before a private window covers it and after.
            let state = store.snapshot()
            let front = store.hostedPrivateSession.map { $0.isInFront ? "private window in front" : "private window behind" } ?? "no private window"
            say("window-state: tabs \(store.tabs.map(\.displayTitle)), showing \(state.panes.compactMap(\.tabID).compactMap { store.tab(id: $0)?.displayTitle }), "
                + "spine \(state.spineState.rawValue), pair \(state.shownPairID != nil), \(front)")
        case "command":
            let results = CommandModel.sections(for: "private window", in: store).flatMap(\.results)
            say("command: typing \"private window\" offers \(results.map(\.title))")
            if let result = results.first(where: { $0.id == argument }) { CommandModel.run(result, in: store) }
            try? await Task.sleep(for: .milliseconds(900))
            ordinary.privateSessions.last?.store.isCommandBarOpen = false
            say("command \(argument): \(ordinary.privateSessions.count) private window(s)")
        #if os(macOS)
        case "menu-report":
            let file = NSApp.mainMenu?.items.first { $0.title == "File" }?.submenu
            let items = file?.items.filter { !$0.isSeparatorItem }.map { item -> String in
                let keys = item.keyEquivalentModifierMask
                let mark = (keys.contains(.control) ? "⌃" : "") + (keys.contains(.option) ? "⌥" : "")
                    + (keys.contains(.shift) ? "⇧" : "") + (keys.contains(.command) ? "⌘" : "")
                return item.keyEquivalent.isEmpty ? item.title : "\(item.title) \(mark)\(item.keyEquivalent.uppercased())"
            } ?? []
            say("File menu: \(items.joined(separator: " · "))")
        case "menu":
            guard let file = NSApp.mainMenu?.items.first(where: { $0.title == "File" })?.submenu,
                  let index = file.items.firstIndex(where: { $0.title == argument }) else { return say("menu: no \(argument)") }
            file.update()
            say("menu \(argument): enabled \(file.items[index].isEnabled)")
            file.performActionForItem(at: index)
            try? await Task.sleep(for: .milliseconds(900))
            ordinary.privateSessions.last?.store.isCommandBarOpen = false
            say("menu \(argument): \(ordinary.privateSessions.count) private window(s)")
        case "close-window":
            guard let window = NSApp.windows.first(where: { $0.title == argument && $0.isVisible }) else {
                return say("close-window: no window titled \(argument)")
            }
            window.performClose(nil)
            try? await Task.sleep(for: .milliseconds(600))
            say("close-window \(argument): \(ordinary.privateSessions.count) private window(s) left")
        case "windows":
            let titles = NSApp.windows.filter { $0.isVisible && $0.frame.width > 200 }.map { "\($0.title) (restorable: \($0.isRestorable))" }
            say("windows: \(titles)")
        case "quit-app":
            say("quitting")
            NSApp.terminate(nil)
        #endif
        default:
            break
        }
    }

    private static func run(_ name: String, _ argument: String, in store: BrowserStore, label: String) async {
        switch name {
        case "go":
            guard let url = URL(string: argument) else { return }
            store.isCommandBarOpen = false
            store.open(url)
        case "tab":
            guard let url = URL(string: argument) else { return }
            store.newTab(url: url)
        case "select":
            if let tab = store.tabs.first(where: { $0.displayTitle == argument || $0.url?.absoluteString == argument }) {
                store.select(tab.id)
            }
        case "spine": if let state = SpineState(rawValue: argument) { store.setSpine(state) }
        case "pair": DebugFlags.toggleTestPair(store)
        case "reader": store.toggleReader()
        case "bar": store.isCommandBarOpen = true
        case "close-tab": store.closeFocusedTab()
        case "reopen": store.reopenClosedTab()
        case "glance": if let url = URL(string: argument) { store.openGlance(url, from: store.focusedPane.tabID, origin: nil) }
        case "keep-glance": store.keepGlance()
        case "pin":
            store.togglePinFocused()
            say("\(label) pin: tiers now \(store.tabs.map(\.tier.rawValue))")
        case "archive":
            store.archiveAllToday()
            try? await Task.sleep(for: .seconds(1))
            say("\(label) archive: \(store.archive.count) archived, \(store.tabs.count) tabs")
        case "incoming":
            guard let url = URL(string: argument) else { return }
            store.openIncoming(url)
            say("\(label) incoming: \(label) window has \(store.tabs.filter { $0.url == url }.count) tab(s) at it, "
                + "ordinary windows have \(store.ordinaryLibrary.tabs.filter { $0.url == url }.count)")
        case "eval":
            guard let tabID = store.focusedPane.tabID, let view = store.engine.loadedView(tabID) else {
                return say("\(label) eval: no page")
            }
            let answer = try? await view.evaluateJavaScript(argument)
            say("\(label) eval \(argument) = \(answer.map { String(describing: $0) } ?? "nil") at \(view.url?.absoluteString ?? "nowhere")")
        default:
            break
        }
    }

    private static func report(_ ordinary: Library) {
        say("report: \(ordinary.privateSessions.count) private window(s) open; ordinary library has \(ordinary.tabs.count) tabs, "
            + "\(ordinary.history.visits.count) visits, \(ordinary.archive.count) archived, \(ordinary.recentlyClosed.count) recently closed")
        for session in ordinary.privateSessions {
            say("report: private window \(session.id.uuidString.prefix(8)) has \(session.library.tabs.count) tabs, "
                + "\(session.library.history.visits.count) visits, persistent data store: \(session.library.engine.dataStore(for: nil).isPersistent)")
        }
        for gone in ended {
            say("report: closed private window \(gone.id.uuidString.prefix(8)): library \(gone.library == nil ? "released" : "ALIVE"), "
                + "window \(gone.store == nil ? "released" : "ALIVE"), engine \(gone.engine == nil ? "released" : "ALIVE"), "
                + "data store \(gone.dataStore == nil ? "released" : "ALIVE")")
        }
    }
}
#endif
