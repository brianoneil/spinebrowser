#if DEBUG
import Foundation
import SwiftUI
#if os(macOS)
import WebKit
#endif

/// Run in a disposable SPINE_PROFILE with SPINE_STAGE=controls-check:/path/to/report.
@MainActor
enum ControlsCheck {
    static func run(_ store: BrowserStore, output: String) async {
        guard DebugFlags.profile?.hasPrefix("ControlsCheck-") == true else { return }
        var report = ""
        func check(_ condition: Bool, _ name: String) {
            report += (condition ? "PASS " : "FAIL ") + name + "\n"
        }

        let vertical = CGRect(x: 457, y: 0, width: 37, height: 669)
        let horizontal = CGRect(x: 0, y: 457, width: 669, height: 37)
        func posture(_ width: CGFloat, leading: CGFloat = 0, trailing: CGFloat = 0,
                     ownBar: Bool = false, division: CGRect? = nil, bent: Bool = false) -> BrowserPosture {
            let insets = EdgeInsets(top: 0, leading: leading, bottom: 0, trailing: trailing)
            return BrowserPosture.resolve(width: width, insets: insets, ownBar: ownBar, division: division, bent: bent)
        }
        check(posture(466, trailing: 84) == .compact, "cover stays compact")
        check(posture(678, leading: 84) == .compact, "cover with camera on left stays compact")
        check(posture(678, trailing: 84) == .compact, "cover with camera on right stays compact")
        check(posture(669, division: horizontal) == .compact, "upright inner display focuses one pane")
        check(posture(669, division: horizontal, bent: true) == .tabletop, "horizontal crease separates controls")
        check(posture(951, division: vertical) == .wide, "flat inner display fits two panes")
        check(posture(951, division: vertical, bent: true) == .book, "vertical crease opens book")
        check(posture(599, ownBar: true) == .compact && posture(600, ownBar: true) == .wide,
              "desktop and tablet split at the window threshold")
        let canDock = store.hasRoomForSpine
        let docked = store.spineState
        store.hasRoomForSpine = false
        store.cycleSpine()
        check(store.isSidebarOverlayOpen && store.spineAction == "Hide sidebar", "overlay opens and reports its state")
        store.cycleSpine()
        check(!store.isSidebarOverlayOpen && store.spineAction == "Show sidebar" && store.spineState == docked,
              "closing overlay preserves docked width")
        store.hasRoomForSpine = canDock

        let rows = CommandModel.sections(for: "", in: store).flatMap(\.results)
        var selection = CommandSelection()
        check(selection.active(in: rows, query: "") == nil, "empty query has no implicit action")
        selection.move(1, in: rows, query: "")
        check(!rows.isEmpty && selection.id == rows.first?.id, "Down picks first result")
        selection.move(1, in: rows, query: "")
        check(rows.count > 1 && selection.id == rows.dropFirst().first?.id, "Down advances")
        check(selection.active(in: Array(rows.reversed()), query: "")?.id == selection.id, "reordering preserves selection")
        check(selection.active(in: [], query: "x") == nil, "lost selection cannot submit another action")
        for _ in 0...rows.count { selection.move(-1, in: rows, query: "") }
        check(selection.id == rows.first?.id, "Up stops at first result")
        let library = store.library
        let space = store.activeSpace.id
        let left = store.newTab()
        let right = library.insertTab(url: nil, spaceID: space)
        store.openPair(with: right.id)
        check(store.isPair && store.pairAction == "Separate tabs", "Pair advertises separation")
        if let shown = store.shownPair {
            check(store.focusedSide(of: shown) == 1, "Pair starts with only the chosen partner focused")
            store.select(left.id)
            check(store.focusedSide(of: shown) == 0, "selecting the first member moves Pair focus left")
            store.focusOtherPane()
            check(store.focusedSide(of: shown) == 1, "switching panes moves Pair focus right")
            store.swapPair()
            check(store.focusedSide(of: shown) == 0 && store.focusedTab?.id == right.id,
                  "swapping sides follows the focused tab")
            store.swapPair()
        }
        store.closePair(keeping: 0)
        check(!store.isPair && store.focusedTab?.id == left.id && store.tab(id: right.id) != nil, "separation keeps both tabs")

        let first = library.insertTab(url: URL(string: "https://first.invalid"), title: "First", spaceID: space)
        let second = library.insertTab(url: URL(string: "https://second.invalid"), title: "Second", spaceID: space)
        let pair = TabPair(tabIDs: [first.id, second.id])
        library.addPair(pair)
        check(store.focusedSide(of: pair) == nil, "waiting Pair has no selected member")
        let candidate = library.insertTab(url: URL(string: "https://choice.invalid"), title: "Field notes", spaceID: space)
        let initialCount = store.tabs.count
        store.togglePair()
        check(store.isChoosingPair && !store.isPair && store.focusedTab?.id == left.id && store.tabs.count == initialCount,
              "Pair asks before changing focus or creating tabs")
        let choices = CommandModel.sections(for: "", in: store, clipboardHasLink: true).flatMap(\.results)
        check(choices.first?.id == "pair-new" && choices.dropFirst().first?.id == "pair-\(candidate.id)",
              "New tab and most recent available partner lead the chooser")
        check(!choices.contains { ["pair-\(first.id)", "pair-\(second.id)", "pair-\(left.id)", "paste"].contains($0.id) },
              "chooser skips saved Pairs, current tab and clipboard")
        check(CommandModel.completion(for: "choi", in: store) == nil &&
              CommandModel.sections(for: "missing-tab-999", in: store).flatMap(\.results).isEmpty,
              "unmatched text never opens a site or runs a command")
        store.isCommandBarOpen = false
        check(!store.isChoosingPair && !store.isPair && store.tabs.count == initialCount && store.focusedTab?.id == left.id,
              "cancel leaves original tab alone")
        let pairCommand = CommandModel.sections(for: "pair", in: store).flatMap(\.results).first { $0.id == "pair" }
        if let pairCommand { CommandModel.run(pairCommand, in: store) }
        let match = CommandModel.sections(for: "field notes", in: store).flatMap(\.results).first
        check(match?.id == "pair-\(candidate.id)", "Pair command opens searchable tab choices")
        if let match { CommandModel.run(match, in: store) }
        check(store.shownTabIDs == [left.id, candidate.id] && store.focusedTab?.id == candidate.id && !store.isCommandBarOpen,
              "choosing a tab focuses that exact partner")
        store.closePair(keeping: 0)
        store.togglePair()
        let stalePair = TabPair(tabIDs: [candidate.id, right.id])
        library.addPair(stalePair)
        if let match { CommandModel.run(match, in: store) }
        check(!store.isPair && store.isChoosingPair && store.pair(id: stalePair.id) == stalePair,
              "stale result cannot break another Pair")
        library.removePair(stalePair.id)
        if let fresh = choices.first { CommandModel.run(fresh, in: store) }
        check(store.isPair && store.focusedTab?.url == nil && store.tabs.count == initialCount + 1 &&
              store.isCommandBarOpen && !store.isChoosingPair, "New tab opens address entry in the new half")
        store.isCommandBarOpen = false
        store.closePair(keeping: 0)
        let before = library.today(in: space).map(\.id)
        let count = library.archive.count
        library.archiveToday([first.id, second.id, left.id])
        try? await Task.sleep(for: .milliseconds(200))
        check(library.archive.count == count + 2 && store.focusedTab?.id == left.id, "shelving skips visible tab")
        if let batch = library.lastShelved[space] {
            library.undoShelving(in: space, batchID: UUID())
            check(library.archive.count == count + 2, "stale Undo ignored")
            library.undoShelving(in: space, batchID: batch.id)
        }
        check(library.today(in: space).map(\.id) == before && library.archive.count == count, "Undo restores order and consumes archive entries")
        check(library.pair(id: pair.id) == pair && store.focusedTab?.id == left.id, "Undo restores Pair without stealing focus")
        let originalArchive = library.archive.filter { $0.spaceID == space }.map(\.id)
        let other = store.spaces.first { $0.id != space }
        if let other {
            library.insertTab(url: URL(string: "https://other.invalid"), title: "Other", spaceID: other.id)
        }
        library.sweepArchive(now: .now.addingTimeInterval(48 * 3600))
        try? await Task.sleep(for: .milliseconds(200))
        check(library.tab(id: first.id) == nil && library.tab(id: left.id) != nil, "automatic sweep protects visible tab")
        if let batch = library.lastShelved[space] {
            library.undoShelving(in: space, batchID: batch.id)
        }
        check(library.tab(id: right.id) != nil, "automatic Undo includes blank tabs")
        check(library.today(in: space).map(\.id) == before, "automatic Undo preserves order across Spaces")
        check(library.pair(id: pair.id) == pair, "automatic Undo restores Pair")
        check(library.archive.filter { $0.spaceID == space }.map(\.id) == originalArchive, "automatic Undo restores this Space’s archive")
        check(library.archive.contains { $0.spaceID == other?.id && $0.url.host() == "other.invalid" },
              "Undo leaves other Spaces archived")
        let commands = CommandModel.sections(for: "manage extensions", in: store).flatMap(\.results)
        if let manage = commands.first(where: { $0.id == "manage-extensions" }) {
            CommandModel.run(manage, in: store)
        }
        check(store.isSettingsOpen && store.opensExtensionSettings, "Manage extensions requests its section")
        store.isSettingsOpen = false
        check(!store.opensExtensionSettings, "ordinary Settings opens at General")
        #if os(macOS)
        // During the split animation SwiftUI updates both the outgoing and incoming hosts.
        let pageTab = library.insertTab(url: URL(string: "about:blank"), spaceID: space)
        if let page = store.engine.webView(for: pageTab.id) as? PageWebView {
            let single = WebContainerView()
            let split = WebContainerView()
            single.show(page)
            split.show(page)
            single.show(page)
            check(page.dock.superview === split, "outgoing single card cannot take the Pair's page back")
            single.show(nil)
            check(page.dock.superview === split, "retiring the old card preserves the live Pair")
        } else {
            check(false, "Mac Pair test needs a live page")
        }
        #endif
        try? report.write(toFile: output, atomically: true, encoding: .utf8)
    }
}
#endif
