import Foundation

var failures = 0

func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("ok   \(label)") } else { failures += 1; print("FAIL \(label) \(detail())") }
}

// MARK: What a window leaves behind

// An ordinary window leaves every trace: the rules change nothing for it.
for trace in PrivateRules.Trace.allCases {
    check("ordinary window leaves \(trace)", PrivateRules.leaves(trace, isPrivate: false))
}

// A private window leaves only what the person asked for by name.
let kept: Set<PrivateRules.Trace> = [.setting, .download]
for trace in PrivateRules.Trace.allCases {
    let leaves = PrivateRules.leaves(trace, isPrivate: true)
    check("private window \(kept.contains(trace) ? "leaves" : "leaves no") \(trace)", leaves == kept.contains(trace))
}

// Every trace that touches disk or another device is closed off, one by one, so a trace added
// to the list later has to be decided here too.
let closed: [PrivateRules.Trace] = [
    .historyVisit, .archiveEntry, .closedTabAfterWindow, .faviconCache, .savedState, .restoredWindow,
    .websiteData, .sync, .handoff,
]
check("every trace is decided", Set(closed).union(kept) == Set(PrivateRules.Trace.allCases),
      "\(Set(PrivateRules.Trace.allCases).subtracting(closed).subtracting(kept))")

// MARK: Tiers

for tier in TabTier.allCases {
    check("ordinary window allows \(tier.rawValue)", PrivateRules.allows(tier, isPrivate: false))
}
check("private window allows today", PrivateRules.allows(.today, isPrivate: true))
check("private window refuses pinned", !PrivateRules.allows(.pinned, isPrivate: true))
check("private window refuses essential", !PrivateRules.allows(.essential, isPrivate: true))

// MARK: Links and extensions

check("ordinary window takes links from other apps", PrivateRules.takesIncomingLinks(isPrivate: false))
check("private window takes none", !PrivateRules.takesIncomingLinks(isPrivate: true))
check("ordinary window runs extensions", PrivateRules.runsExtensions(isPrivate: false))
check("private window runs none", !PrivateRules.runsExtensions(isPrivate: true))

// MARK: Drops across the private line

check("a drop with no drag elsewhere lands", !PrivateRules.refusesDrop(foreignDragInFlight: false, sinceForeignDragEnded: nil))
check("a drop while another library drags is refused", PrivateRules.refusesDrop(foreignDragInFlight: true, sinceForeignDragEnded: nil))
check("in flight wins over an old ending", PrivateRules.refusesDrop(foreignDragInFlight: true, sinceForeignDragEnded: 60))
check("a drop just after that drag ended is refused", PrivateRules.refusesDrop(foreignDragInFlight: false, sinceForeignDragEnded: 0.2))
check("refused at the instant it ended", PrivateRules.refusesDrop(foreignDragInFlight: false, sinceForeignDragEnded: 0))
check("a drop well after it ended lands", !PrivateRules.refusesDrop(foreignDragInFlight: false, sinceForeignDragEnded: PrivateRules.dragGrace))
check("a later drag of this window's own lands", !PrivateRules.refusesDrop(foreignDragInFlight: false, sinceForeignDragEnded: 30))
check("a clock that ran backwards doesn't refuse forever", !PrivateRules.refusesDrop(foreignDragInFlight: false, sinceForeignDragEnded: -5))

// MARK: Commands

let everyCommand = [
    "reader", "rename-tab", "pin", "unpin", "move-6F1C", "route-links", "pair", "new", "archive-today", "archive",
    "settings", "import-arc", "extensions", "manage-extensions", "edit-space", "new-space", "new-folder",
    "spine-sidebar", "spine-spines", "spine-rail", "spine-hidden", "private-window", "close-private",
]
for id in everyCommand {
    check("ordinary window offers \(id)", PrivateRules.offers(command: id, isPrivate: false))
}
let offered: Set<String> = [
    "reader", "rename-tab", "pair", "new", "spine-sidebar", "spine-spines", "spine-rail", "spine-hidden",
    "private-window", "close-private",
]
for id in everyCommand {
    let offers = PrivateRules.offers(command: id, isPrivate: true)
    check("private window \(offered.contains(id) ? "offers" : "leaves out") \(id)", offers == offered.contains(id))
}
// Nothing that keeps, files, archives or changes settings gets through, and neither does a
// command this list has never heard of.
for id in ["pin", "archive-today", "archive", "settings", "import-arc", "new-folder", "history", "downloads", "copy-link"] {
    check("private window leaves out \(id)", !PrivateRules.offers(command: id, isPrivate: true))
}

// MARK: iPhone: one window at a time

check("no private window: the ordinary one shows", PrivateRules.front(hasPrivateWindow: false, isInFront: false) == .ordinary)
check("a stale flag with no private window shows the ordinary one", PrivateRules.front(hasPrivateWindow: false, isInFront: true) == .ordinary)
check("a private window in front shows", PrivateRules.front(hasPrivateWindow: true, isInFront: true) == .privateWindow)
check("a private window behind waits", PrivateRules.front(hasPrivateWindow: true, isInFront: false) == .ordinary)
check("with none open the command opens one", PrivateRules.entry(hasPrivateWindow: false) == .open)
check("with one waiting the command shows it", PrivateRules.entry(hasPrivateWindow: true) == .show)

// MARK: Restored windows

check("a restored private window with no session closes", !PrivateRules.keepsRestoredWindow(sessionIsAlive: false))
check("a private window whose session is alive stays", PrivateRules.keepsRestoredWindow(sessionIsAlive: true))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
