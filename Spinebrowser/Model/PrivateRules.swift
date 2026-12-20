import Foundation

/// What a private window may and may not do, in one place. Pure: no state, and nothing from the
/// app but `TabTier`, so Tools/PrivateCheck runs it from the shell.
enum PrivateRules {
    /// What a window can leave behind once it closes or the app quits.
    enum Trace: CaseIterable {
        /// A page in History.
        case historyVisit
        /// A tab shelved in the Archive.
        case archiveEntry
        /// A closed tab ⇧⌘T can still reopen after its window has gone.
        case closedTabAfterWindow
        /// A site icon in the favicon cache on disk.
        case faviconCache
        /// Tabs, Pairs and the window's place in state.json.
        case savedState
        /// The window itself, put back by the system at the next launch.
        case restoredWindow
        /// Cookies, local storage and caches in a data store on disk.
        case websiteData
        /// Open tabs published to the person's other devices, and visits merged into iCloud.
        case sync
        /// The page offered to nearby devices.
        case handoff
        /// A setting the person changed.
        case setting
        /// A file the person downloaded.
        case download
    }

    /// Whether a window leaves this trace. An ordinary window leaves them all. A private window
    /// leaves only what the person asked for by name: a setting they changed, a file they saved.
    static func leaves(_ trace: Trace, isPrivate: Bool) -> Bool {
        guard isPrivate else { return true }
        switch trace {
        case .setting, .download: return true
        case .historyVisit, .archiveEntry, .closedTabAfterWindow, .faviconCache, .savedState,
             .restoredWindow, .websiteData, .sync, .handoff:
            return false
        }
    }

    /// The tiers a tab may hold. A private window's tabs all sit in one list: no Pinned, no Essentials.
    static func allows(_ tier: TabTier, isPrivate: Bool) -> Bool {
        !isPrivate || tier == .today
    }

    /// Links from other apps, Handoff and link rules open in ordinary windows only.
    static func takesIncomingLinks(isPrivate: Bool) -> Bool { !isPrivate }

    static func runsExtensions(isPrivate: Bool) -> Bool { !isPrivate }

    /// How long after a drag ends a drop still counts as that drag's. The drop and the end of the
    /// drag arrive in either order when they happen in two windows.
    static let dragGrace: TimeInterval = 1

    /// Whether a window refuses what's dropped on it. Ordinary windows share one library and a
    /// private window has its own, so a drag that began in another library is one that crossed
    /// between a private window and any other. `sinceForeignDragEnded` is nil when no other
    /// library has had a drag.
    static func refusesDrop(foreignDragInFlight: Bool, sinceForeignDragEnded: TimeInterval?) -> Bool {
        if foreignDragInFlight { return true }
        guard let since = sinceForeignDragEnded else { return false }
        return since >= 0 && since < dragGrace
    }

    /// The command-bar commands a private window offers, by id. A list of what's in, not what's
    /// out, so a command added later stays out of private windows until someone puts it here.
    static func offers(command id: String, isPrivate: Bool) -> Bool {
        guard isPrivate else { return true }
        return privateCommands.contains(id) || id.hasPrefix("spine-")
    }

    private static let privateCommands: Set<String> = [
        "reader", "rename-tab", "pair", "new", "private-window", "close-private",
    ]

    /// Which window an iPhone shows: it has room for one.
    enum Front: Equatable { case ordinary, privateWindow }

    /// The private window sits in front of the ordinary one until it's closed, or until a link
    /// from another app brings the ordinary window forward.
    static func front(hasPrivateWindow: Bool, isInFront: Bool) -> Front {
        hasPrivateWindow && isInFront ? .privateWindow : .ordinary
    }

    /// What the one private-window command does on iPhone, and reads as, from an ordinary window.
    enum Entry: Equatable { case open, show }

    static func entry(hasPrivateWindow: Bool) -> Entry { hasPrivateWindow ? .show : .open }

    /// A private window the system puts back at launch has no session behind it: sessions live
    /// in memory. It closes instead of opening empty.
    static func keepsRestoredWindow(sessionIsAlive: Bool) -> Bool { sessionIsAlive }
}
