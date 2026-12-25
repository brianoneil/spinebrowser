import Foundation

/// Test-only switches, read from the environment or from launch arguments (`-SPINE_SYNC 1`).
/// Release builds ignore them all.
enum DebugFlags {
    /// SPINE_PROFILE=B keeps state, history and the sync ledger in their own folder under its own
    /// device id, so two copies of the Mac app sync with each other like two devices.
    static var profile: String? {
        #if DEBUG
        value("SPINE_PROFILE").flatMap { $0.isEmpty ? nil : $0 }
        #else
        nil
        #endif
    }

    /// The folder in Application Support that holds this install's files.
    static var dataFolder: String { profile.map { "Spinebrowser-\($0)" } ?? "Spinebrowser" }

    /// SPINE_FORCE_PRO=1 unlocks Pro without a purchase.
    static var forcesPro: Bool { flag("SPINE_FORCE_PRO") }

    /// SPINE_SYNC=1 turns sync on without a trip to Settings.
    static var forcesSync: Bool { flag("SPINE_SYNC") }

    /// SPINE_SEED_FOLDERS=1 fills Pinned with a nested folder when it has none.
    static var seedsFolders: Bool { flag("SPINE_SEED_FOLDERS") }

    /// SPINE_OPEN_FOLDER=Treks opens that folder's card at launch, for a snapshot of it.
    static var opensFolder: String? {
        #if DEBUG
        value("SPINE_OPEN_FOLDER").flatMap { $0.isEmpty ? nil : $0 }
        #else
        nil
        #endif
    }

    private static func value(_ name: String) -> String? {
        ProcessInfo.processInfo.environment[name] ?? UserDefaults.standard.string(forKey: name)
    }

    private static func flag(_ name: String) -> Bool {
        #if DEBUG
        value(name) == "1"
        #else
        false
        #endif
    }
}

#if DEBUG
extension DebugFlags {
    /// Sets a window up for a look, from the environment:
    /// - SPINE_SPINE=rail: the Spine's width.
    /// - SPINE_THEME=day or night, whatever the system is wearing.
    /// - SPINE_OPEN_FOLDER=Treks: that folder's card from the strip, or the folder in place in the Sidebar.
    /// - SPINE_STAGE="wait:1;card:Treks;wait:1;select:Basecamp Dolomites": steps, run in order.
    ///   card, close, fold, select, file (tab>folder), unfile, new, rename, delete, spine, wait,
    ///   settings, bar, pair-picker, rename-tab, name-tab (tab>name), bookmarklet, incoming, rule (text>Space),
    ///   profiles (see ProfileProbe; profiles:leave and profiles:check test a quit mid-removal),
    ///   import (an Arc folder, brought in with the preview's starting choices),
    ///   import-sheet (start, found or done>an Arc folder: the import sheet on that moment),
    ///   inspector (on, off, log, menu:link, menu:page, menu:alt-link, menu:alt-page; see InspectorProbe).
    ///   Tab actions (copy-link, duplicate, archive-others, back-to-saved, dump-tabs…): see TabActionsDebug.
    ///   downloads and download-* (see DownloadsDebug).
    ///   Private windows have their own steps: see PrivateDebug.
    @MainActor
    static func stage(_ store: BrowserStore) async {
        if let state = value("SPINE_SPINE").flatMap(SpineState.init(rawValue:)) { store.setSpine(state) }
        if let theme = value("SPINE_THEME").flatMap(BrowserSettings.Theme.init(rawValue:)) {
            store.updateSettings { $0.theme = theme }
        }
        var steps = value("SPINE_STAGE")?.split(separator: ";").map(String.init) ?? []
        if let name = opensFolder { steps.insert(store.showsStrip ? "card:\(name)" : "fold:\(name)", at: 0) }
        guard !steps.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(700))
        // A fresh window raises the command bar, which would put a card away.
        store.isCommandBarOpen = false
        try? await Task.sleep(for: .milliseconds(300))
        func folder(_ name: String) -> TabFolder? { store.folders.first { $0.name == name } }
        func tab(_ title: String) -> BrowserTab? {
            store.tabs.first { $0.title == title || $0.displayTitle == title || $0.url?.host() == title }
        }
        for step in steps {
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            let argument = parts.count > 1 ? parts[1] : ""
            switch parts[0] {
            case "wait": try? await Task.sleep(for: .seconds(Double(argument) ?? 1))
            case "card": if let folder = folder(argument) { store.toggleFolderCard(folder.id) }
            case "close": store.closeFolderCard()
            case "fold": if let folder = folder(argument) { store.setFolder(folder.id, open: !folder.isOpen) }
            case "select": if let tab = tab(argument) { store.select(tab.id) }
            case "space":
                if let space = store.spaces.first(where: { $0.name == argument }) { store.switchSpace(to: space.id) }
            case "drop-pinned":
                if let tab = tab(argument) {
                    store.beginDrag(.tab(tab.id))
                    store.drop(nil, keepingAs: .pinned)
                }
            case "unfile": if let tab = tab(argument) { store.file(tab.id, in: nil) }
            case "file":
                let names = argument.split(separator: ">").map(String.init)
                if names.count == 2, let tab = tab(names[0]), let folder = folder(names[1]) { store.file(tab.id, in: folder.id) }
            case "new": store.newFolder(in: folder(argument)?.id)
            case "rename": if let folder = folder(argument) { store.beginRenaming(folder.id) }
            case "delete": if let folder = folder(argument) { store.deleteFolder(folder.id) }
            case "spine": if let state = SpineState(rawValue: argument) { store.setSpine(state) }
            case "settings": store.isSettingsOpen = true
            case "bar": store.isCommandBarOpen = true
            case "pair-picker": store.togglePair()
            case "rename-tab": if let tab = tab(argument) { store.beginRenamingTab(tab.id) }
            case "name-tab":
                let names = argument.split(separator: ">").map(String.init)
                if names.count == 2, let tab = tab(names[0]) { store.library.setCustomTitle(names[1], for: tab.id) }
            case "bookmarklet": store.keepBookmarklet(argument)
            case "run-bookmarklet": if let tab = store.tabs.first(where: \.isBookmarklet) { store.select(tab.id) }
            case "incoming": if let url = URL(string: argument) { store.openIncoming(url) }
            case "rule":
                let parts = argument.split(separator: ">").map(String.init)
                if parts.count == 2, let space = store.spaces.first(where: { $0.name == parts[1] }) {
                    store.library.addLinkRule(match: parts[0], spaceID: space.id)
                }
            case "profiles": await ProfileProbe.run(store, mode: argument)
            case "controls-check": await ControlsCheck.run(store, output: argument)
            case "history": await HistoryProbe.run(store, argument)
            case "inspector": await InspectorProbe.run(store, mode: argument)
            case "import": await ArcImportDebug.run(folder: ArcImportDebug.folder(argument), store: store)
            case "import-sheet":
                let parts = argument.split(separator: ">", maxSplits: 1).map(String.init)
                ArcImportDebug.pending = (parts[0], ArcImportDebug.folder(parts.count > 1 ? parts[1] : "arc-import-test"))
                store.isImportOpen = true
            case let name where TabActionsDebug.steps.contains(name): TabActionsDebug.run(name, argument, store: store)
            case let name where name.hasPrefix("download"): DownloadsDebug.run(name, argument, in: store)
            case let name where name.hasPrefix("media-"): await MediaDebug.step(name, argument, store)
            default: await PrivateDebug.step(parts[0], argument, in: store)
            }
        }
    }

    /// Scripted probes need a complete Pair without interactive input.
    @MainActor
    static func toggleTestPair(_ store: BrowserStore) {
        if store.isPair { store.closePair(); return }
        let recent = store.pairCandidates.max { $0.lastActiveAt < $1.lastActiveAt }
        store.openPair(with: recent?.id ?? store.library.insertTab(url: nil, spaceID: store.activeSpace.id).id)
    }
}
#endif
