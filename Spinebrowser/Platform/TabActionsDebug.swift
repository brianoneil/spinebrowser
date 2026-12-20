#if DEBUG
import Foundation
#if os(macOS)
import AppKit
#endif

/// SPINE_STAGE steps for the tab actions, so they can be driven and checked without a hand on the
/// app. Tabs are named by title or host, as in the other steps.
/// - copy-link:Tab, copy-markdown:Tab: copy the tab's link.
/// - duplicate:Tab, archive-others:Tab, archive-below:Tab, archive-today.
/// - back-to-saved:Tab, send-pinned-back.
/// - open:address (in the focused tab), new-tab:address, keep:address (pins it), pin:Tab, essential:Tab.
/// - pair:Tab: opens a Pair with that tab across from the one on screen.
/// - command:words: runs the first tab action the command bar offers for those words.
/// - menu:Title: picks that item from the Mac's menu bar, if it's enabled.
/// - dump-tabs:path, dump-copied:path, dump-menu:path: write what the app holds to a file.
@MainActor
enum TabActionsDebug {
    /// The text the last Copy Link put on the clipboard.
    static var lastCopied: String?
    /// What the last command: or menu: step found.
    static var lastPick = "-"

    static let steps: Set<String> = [
        "copy-link", "copy-markdown", "duplicate", "archive-others", "archive-below", "archive-today",
        "back-to-saved", "send-pinned-back", "open", "new-tab", "keep", "pin", "essential", "pair", "command", "menu",
        "dump-tabs", "dump-copied", "dump-menu",
    ]

    static func run(_ step: String, _ argument: String, store: BrowserStore) {
        func tab(_ title: String) -> BrowserTab? {
            store.tabs.first { $0.title == title || $0.displayTitle == title || $0.url?.host() == title }
        }
        switch step {
        case "copy-link": if let tab = tab(argument) { store.copyLink(of: tab) }
        case "copy-markdown": if let tab = tab(argument) { store.copyLink(of: tab, asMarkdown: true) }
        case "duplicate": if let tab = tab(argument) { store.duplicate(tab.id) }
        case "archive-others":
            if let tab = tab(argument) { store.archiveToday(store.otherTodayTabs(than: tab), keeping: tab.id) }
        case "archive-below":
            if let tab = tab(argument) { store.archiveToday(store.todayTabs(below: tab), keeping: tab.id) }
        case "archive-today": store.archiveAllToday()
        case "back-to-saved": if let tab = tab(argument) { store.returnToSavedAddress(tab.id) }
        case "send-pinned-back": store.sendPinnedBack(in: store.focusedPane.spaceID)
        case "open": if let url = URL(string: argument) { store.open(url) }
        case "new-tab": if let url = URL(string: argument) { store.newTab(url: url) }
        case "keep":
            if let url = URL(string: argument) { store.library.keep(url, as: .pinned, spaceID: store.focusedPane.spaceID) }
        case "pair": if let tab = tab(argument) { store.openPair(with: tab.id) }
        case "pin": if let tab = tab(argument) { store.setTier(.pinned, for: tab.id) }
        case "essential": if let tab = tab(argument) { store.setTier(.essential, for: tab.id) }
        case "command":
            let results = CommandModel.sections(for: argument, in: store).flatMap(\.results)
            let found = results.first { if case .tabAction = $0.kind { true } else { false } }
            lastPick = found.map { "command \($0.title) | \($0.subtitle ?? "-")" } ?? "command not offered: \(argument)"
            if let found { CommandModel.run(found, in: store) }
        case "menu": pickMenuItem(argument)
        case "dump-tabs": write(tabs(in: store), to: argument)
        case "dump-copied": write(copied(), to: argument)
        case "dump-menu": write(menuItems(), to: argument)
        default: break
        }
    }

    private static func write(_ text: String, to path: String) {
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    private static func tabs(in store: BrowserStore) -> String {
        let spaceID = store.focusedPane.spaceID
        func line(_ tab: BrowserTab) -> String {
            let current = store.runtime[tab.id]?.currentURL?.absoluteString ?? "-"
            let marks = [
                store.shownTabIDs.contains(tab.id) ? "shown" : nil,
                store.hasLeftSavedAddress(tab) ? "strayed" : nil,
            ].compactMap { $0 }.joined(separator: ",")
            return "  \(tab.displayTitle) | saved \(tab.url?.absoluteString ?? "-") | now \(current) | \(marks)"
        }
        var lines = [
            "space: \(store.activeSpace.name)",
            "focused: \(store.focusedTab?.displayTitle ?? "-")",
            "notice: \(store.copyNotice?.text ?? "-")",
            "pick: \(lastPick)",
            "can archive today: \(store.canArchiveToday)",
            "essentials:",
        ]
        lines += store.essentials.map(line)
        lines.append("pinned:")
        lines += store.pinned(in: spaceID).map(line)
        lines.append("today:")
        lines += store.today(in: spaceID).map(line)
        lines.append("archive:")
        lines += store.archive.prefix(12).map { "  \($0.title) | \($0.url.absoluteString)" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// What Copy Link said it copied, and on the Mac what the clipboard holds right now.
    private static func copied() -> String {
        var lines = ["copied: \(lastCopied ?? "-")"]
        #if os(macOS)
        let board = NSPasteboard.general
        lines.append("pasteboard string: \(board.string(forType: .string) ?? "-")")
        lines.append("pasteboard url: \(board.string(forType: .URL) ?? "-")")
        #endif
        return lines.joined(separator: "\n") + "\n"
    }

    #if os(macOS)
    private static func eachMenuItem(_ visit: (NSMenu, Int, NSMenuItem, String) -> Void) {
        for top in NSApp.mainMenu?.items ?? [] {
            guard let menu = top.submenu else { continue }
            menu.update()
            for (index, item) in menu.items.enumerated() { visit(menu, index, item, top.title) }
        }
    }
    #endif

    private static func pickMenuItem(_ title: String) {
        #if os(macOS)
        var outcome = "menu item not found: \(title)"
        var done = false
        eachMenuItem { menu, index, item, top in
            guard !done, item.title == title else { return }
            done = true
            if item.isEnabled {
                menu.performActionForItem(at: index)
                outcome = "menu \(top) > \(title): picked"
            } else {
                outcome = "menu \(top) > \(title): disabled"
            }
        }
        lastPick = outcome
        #else
        lastPick = "menu: the Mac only"
        #endif
    }

    private static func menuItems() -> String {
        #if os(macOS)
        var lines = ["key window: \(NSApp.keyWindow != nil), active: \(NSApp.isActive)"]
        eachMenuItem { _, _, item, top in
            guard !item.isSeparatorItem else { return }
            let flags = item.keyEquivalentModifierMask
            let keys = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
                + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
            let shortcut = item.keyEquivalent.isEmpty ? "-" : keys + item.keyEquivalent
            lines.append("\(top) > \(item.title) | \(shortcut) | \(item.isEnabled ? "enabled" : "disabled")")
        }
        return lines.joined(separator: "\n") + "\n"
        #else
        return "the Mac only\n"
        #endif
    }
}
#endif
