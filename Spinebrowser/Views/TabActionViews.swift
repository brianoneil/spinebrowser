import SwiftUI

/// A tab's menu: copy its link, duplicate it, and for a kept tab that has browsed away, the way
/// back to its saved address. Ends with a divider, so the menu's next group starts clean.
struct TabLinkItems: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if store.hasLink(tab) {
            Button("Copy link", systemImage: "link") { store.copyLink(of: tab) }
            Button("Copy link as Markdown", systemImage: "link.badge.plus") { store.copyLink(of: tab, asMarkdown: true) }
            Button("Duplicate tab", systemImage: "plus.square.on.square") {
                withAnimation(Motion.spring(reduce: reduceMotion)) { _ = store.duplicate(tab.id) }
            }
            if store.hasLeftSavedAddress(tab) {
                Button("Back to the saved address", systemImage: "arrow.uturn.backward.circle") {
                    store.returnToSavedAddress(tab.id)
                }
            }
            Divider()
        }
    }
}

/// A Today tab's menu: shelve the rest of Today, or what sits below this tab. Each shows only
/// when it has tabs to shelve.
struct TabArchiveItems: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store

    var body: some View {
        if tab.tier == .today {
            let others = store.otherTodayTabs(than: tab)
            let below = store.todayTabs(below: tab)
            if !others.isEmpty {
                Button("Archive other Today tabs", systemImage: "archivebox") {
                    store.archiveToday(others, keeping: tab.id)
                }
            }
            if !below.isEmpty {
                Button("Archive Today tabs below", systemImage: "arrow.down.to.line") {
                    store.archiveToday(below, keeping: tab.id)
                }
            }
        }
    }
}

extension TabActions {
    /// The Tabs menu's tab actions, for the tab in the focused window. Built in place in
    /// `BrowserCommands`, so the menu bar and the ⌘ overlay list them with their shortcuts.
    @ViewBuilder
    static func menuItems(for store: BrowserStore?) -> some View {
        let tab = store?.focusedTab
        let hasLink = store?.hasLink(tab) ?? false
        let strayed = tab.map { store?.hasLeftSavedAddress($0) ?? false } ?? false
        Divider()
        Button("Copy Link") { if let tab { store?.copyLink(of: tab) } }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(!hasLink)
        Button("Copy Link as Markdown") { if let tab { store?.copyLink(of: tab, asMarkdown: true) } }
            .keyboardShortcut("c", modifiers: [.command, .shift, .option])
            .disabled(!hasLink)
        Button("Duplicate Tab") { if let tab { store?.duplicate(tab.id) } }
            .disabled(!hasLink)
        Divider()
        Button("Archive Today Tabs") { store?.archiveAllToday() }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(!(store?.canArchiveToday ?? false))
        Divider()
        Button("Back to the Saved Address") { if let tab { store?.returnToSavedAddress(tab.id) } }
            .disabled(!strayed)
        Button("Send Pinned Tabs Back to Their Saved Addresses") {
            if let store { store.sendPinnedBack(in: store.focusedPane.spaceID) }
        }
        .disabled(store.map { $0.strayedPinned(in: $0.focusedPane.spaceID).isEmpty } ?? true)
    }
}
