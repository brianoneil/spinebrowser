import SwiftUI
#if os(macOS)
import AppKit
#endif

extension FocusedValues {
    /// The window the keyboard is talking to.
    @Entry var browser: BrowserStore?
}

/// The menu bar and its shortcuts. On iPad they show in the menu bar and when you hold ⌘;
/// the same commands carry over to the Mac.
struct BrowserCommands: Commands {
    /// What every window shares, for commands that work with no window open.
    var library: Library?
    @FocusedValue(\.browser) private var store

    var body: some Commands {
        CommandGroup(after: .newItem) {
            PrivateWindowCommands(store: store, library: library)
            Button("New Tab") { store?.newTab() }
                .keyboardShortcut("t")
                .disabled(store == nil)
        }

        CommandGroup(replacing: .sidebar) {
            Button(spineLabel) { store?.cycleSpine() }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(store == nil)
            Divider()
            Button("Reload Page") { act { $0.engine.reload($1) } }
                .keyboardShortcut("r")
                .disabled(focusedTabID == nil)
            Button("Zoom In") { act { $0.engine.zoom($1, by: 0.1) } }
                .keyboardShortcut("+")
                .disabled(focusedTabID == nil)
            Button("Zoom Out") { act { $0.engine.zoom($1, by: -0.1) } }
                .keyboardShortcut("-")
                .disabled(focusedTabID == nil)
            Button("Actual Size") { act { $0.engine.zoom($1, by: nil) } }
                .keyboardShortcut("0")
                .disabled(focusedTabID == nil)
            Divider()
            Button(store?.focusedReader != nil ? "Hide Reader" : "Show Reader") { store?.toggleReader() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!(store?.canRead(store?.focusedPane.tabID) ?? false))
        }

        CommandMenu("History") {
            Button("Back") { store?.goBack() }
                .keyboardShortcut("[")
                .disabled(!(store?.canGoBack ?? false))
            Button("Forward") { act { $0.engine.goForward($1) } }
                .keyboardShortcut("]")
                .disabled(!(store?.focusedRuntime.canGoForward ?? false))
            Divider()
            Button("Show History") { store?.showHistory() }
                .keyboardShortcut("y")
                .disabled(store?.isPrivate ?? true)
            Button("Show the Archive") { store?.isArchiveOpen = true }
                .keyboardShortcut("y", modifiers: [.command, .shift])
                .disabled(store?.isPrivate ?? true)
            Button("Downloads") { store?.showDownloads() }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(store == nil)
        }

        CommandMenu("Tabs") {
            Button("Search or Command") { store?.isCommandBarOpen = true }
                .keyboardShortcut("l")
                .disabled(store == nil)
            Button("Reopen Closed Tab") { store?.reopenClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(store?.library.recentlyClosed.isEmpty ?? true)
            Button("Close Tab") { closeTab() }
                .keyboardShortcut("w")
                .disabled(!canCloseTab)
            TabActions.menuItems(for: store)
            Divider()
            Button("Next Tab") { store?.stepTab(by: 1) }
                .keyboardShortcut(.tab, modifiers: .control)
                .disabled(store == nil)
            Button("Previous Tab") { store?.stepTab(by: -1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled(store == nil)
            ForEach(1...9, id: \.self) { number in
                Button(number == 9 ? "Last Tab" : "Tab \(number)") { store?.selectTab(at: number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")))
                    .disabled(store == nil)
            }
            Divider()
            Button(pinLabel) { store?.togglePinFocused() }
                .keyboardShortcut("d")
                .disabled(store?.focusedTab == nil || store?.focusedTab?.tier == .essential || store?.isPrivate == true)
            Button(store?.pairAction ?? "Pair with another tab…") { store?.togglePair() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(store == nil)
            Button("Focus the Other Window") { store?.focusOtherPane() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(store?.isPair != true)
            Button("Swap Sides") { store?.swapPair() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(store?.isPair != true)
            TabMediaCommands(store: store)
        }

        CommandMenu("Spaces") {
            if let store {
                ForEach(Array(store.spaces.enumerated()), id: \.element.id) { index, space in
                    Button(space.name) { store.switchSpace(to: space.id) }
                        .keyboardShortcut(index < 9 ? KeyEquivalent(Character("\(index + 1)")) : "0", modifiers: .control)
                        .disabled(index >= 9 || store.focusedPane.spaceID == space.id)
                }
            }
        }

        #if os(macOS)
        // ⌘W belongs to Close Tab (see MacCloseShortcut), so the window takes ⌘⇧W.
        CommandGroup(after: .newItem) {
            Button("Close Window") { (NSApp.keyWindow ?? NSApp.mainWindow)?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { store?.isSettingsOpen = true }
                .keyboardShortcut(",")
                .disabled(store?.isPrivate ?? true)
        }

        CommandGroup(after: .textEditing) {
            Button("Find…") { store?.isFindOpen = true }
                .keyboardShortcut("f")
                .disabled(store == nil)
            Button("Find Next") { store?.findNext() }
                .keyboardShortcut("g")
                .disabled(store?.findText.isEmpty ?? true)
            Button("Find Previous") { store?.findPrevious() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(store?.findText.isEmpty ?? true)
        }

        CommandGroup(replacing: .printItem) {
            Button("Print…") { act { $0.engine.printPage($1) } }
                .keyboardShortcut("p")
                .disabled(focusedTabID == nil)
        }
        #endif

        #if os(macOS) && DEBUG
        CommandMenu("Debug") {
            Button("Dump Window") { DebugSnapshot.captureNow() }
                .keyboardShortcut("d", modifiers: [.command, .option, .control])
            Button("Test Glance") { act { $0.engine.debugContextMenu($1) } }
                .disabled(focusedTabID == nil)
        }
        #endif
    }

    private var focusedTabID: UUID? { store?.focusedPane.tabID }

    /// Closes the focused tab. On the Mac, a window with no tab left closes, as in Safari.
    private func closeTab() {
        if focusedTabID != nil {
            store?.closeFocusedTab()
        } else {
            #if os(macOS)
            (NSApp.keyWindow ?? NSApp.mainWindow)?.performClose(nil)
            #endif
        }
    }

    private var canCloseTab: Bool {
        #if os(macOS)
        true
        #else
        focusedTabID != nil
        #endif
    }

    /// Runs a page action on the focused window's tab.
    private func act(_ action: (BrowserStore, UUID) -> Void) {
        guard let store, let tabID = focusedTabID else { return }
        action(store, tabID)
    }

    private var spineLabel: String {
        store?.spineState == .hidden ? "Show the Spine" : "Change the Spine"
    }

    private var pinLabel: String {
        store?.focusedTab?.tier == .pinned ? "Unpin Tab" : "Pin Tab"
    }
}

#if os(macOS)
/// Gives ⌘W to Tabs > Close Tab. AppKit adds its own File > Close with the same shortcut, which wins,
/// and no SwiftUI command group removes it. So the key is taken before the menus see it.
@MainActor
enum MacCloseShortcut {
    static func install() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" else { return event }
            // A panel such as About has no tabs, so it closes itself.
            if let panel = NSApp.keyWindow as? NSPanel {
                panel.performClose(nil)
                return nil
            }
            guard claimMenuItem() != nil, let menu = NSApp.mainMenu else { return event }
            // The menu's own key handling, so SwiftUI refreshes the command before running it.
            // Ahead of the page, which would otherwise get the key first.
            return menu.performKeyEquivalent(with: event) ? nil : event
        }
        // SwiftUI rebuilds its menus as state changes, so the shortcut shown there is put back each time.
        NotificationCenter.default.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { _ = claimMenuItem() }
        }
    }

    /// Moves the ⌘W label from the system's Close to Close Tab, and returns Close Tab.
    private static func claimMenuItem() -> NSMenuItem? {
        let items = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
        guard let closeTab = items.first(where: { $0.title == "Close Tab" }) else { return nil }
        for item in items where item.action == #selector(NSWindow.performClose(_:)) && !item.isHidden {
            item.keyEquivalent = ""
            item.isHidden = true
        }
        if closeTab.keyEquivalent != "w" {
            closeTab.keyEquivalent = "w"
            closeTab.keyEquivalentModifierMask = .command
        }
        return closeTab
    }
}
#endif
