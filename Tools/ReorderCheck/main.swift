import Foundation

var failures = 0
var names: [UUID: String] = [:]
func name(_ id: UUID?) -> String { id.map { names[$0] ?? "?" } ?? "nil" }

func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("ok   \(label)") } else { failures += 1; print("FAIL \(label) \(detail())") }
}

let S = UUID(), S2 = UUID()
func T(_ n: String, _ tier: TabTier = .pinned, space: UUID? = S, folder: UUID? = nil) -> BrowserTab {
    let t = BrowserTab(title: n, tier: tier, spaceID: tier == .essential ? nil : space, folderID: folder); names[t.id] = n; return t
}
func F(_ n: String, space: UUID = S, parent: UUID? = nil, before: UUID? = nil) -> TabFolder {
    let f = TabFolder(name: n, spaceID: space, parentID: parent, beforeTabID: before); names[f.id] = n; return f
}

/// Applies a move and reads every container back.
func run(_ m: Model, _ line: PinnedLine, _ place: LinePlace, spaces: [UUID] = [S]) -> Model? {
    guard let r = m.reorder(spaces).moving(line, to: place) else { return nil }
    var next = m; next.tabs = r.tabs; next.folders = r.folders
    // Invariant: every container reads back as the lines the move meant.
    for (c, expected) in r.lines {
        let actual = next.pinnedEntries(in: c.spaceID, folder: c.folderID).map(\.id)
        check("  read-back \(name(c.folderID))", actual == expected.map(\.id),
              "got \(actual.map(name)) want \(expected.map(\.id).map(name))")
    }
    return next
}
func top(_ m: Model, _ s: UUID = S) -> [String] { m.pinnedEntries(in: s, folder: nil).map { name($0.id) } }
func inside(_ m: Model, _ f: TabFolder) -> [String] { m.pinnedEntries(in: f.spaceID, folder: f.id).map { name($0.id) } }
let topC = PinnedContainer(spaceID: S, folderID: nil)

// 1. Move the first Pinned tab to the end.
do {
    let a = T("A"), b = T("B"), c = T("C")
    let m = Model(tabs: [a, b, c], folders: [])
    let n = run(m, .tab(a.id), .pinned(topC, before: nil))!
    check("1 first tab to end", top(n) == ["B", "C", "A"], "\(top(n))")
}

// 2. Move a tab above a folder that was anchored to it.
do {
    let a = T("A"), b = T("B")
    let f = F("F", before: b.id)       // A, F, B
    let m = Model(tabs: [a, b], folders: [f])
    check("2 setup", top(m) == ["A", "F", "B"], "\(top(m))")
    let n = run(m, .tab(b.id), .pinned(topC, before: f.id))!
    check("2 tab above its folder", top(n) == ["A", "B", "F"], "\(top(n))")
    check("2 folder re-anchored to nothing", n.folder(id: f.id)?.beforeTabID == nil)
}

// 3. Move a folder between two tabs.
do {
    let a = T("A"), b = T("B")
    let f = F("F")                     // A, B, F
    let m = Model(tabs: [a, b], folders: [f])
    let n = run(m, .folder(f.id), .pinned(topC, before: b.id))!
    check("3 folder between tabs", top(n) == ["A", "F", "B"], "\(top(n))")
    check("3 tabs unmoved", n.tabs.map(\.id) == m.tabs.map(\.id))
}

// 4. Move a folder into another folder at position 0.
do {
    let x = F("X"), y = F("Y")
    let a = T("A", folder: x.id), b = T("B", folder: x.id)
    let inner = F("I", parent: x.id)
    let m = Model(tabs: [a, b], folders: [x, inner, y])   // top: X, Y; X: A, B, I
    let n = run(m, .folder(y.id), .pinned(PinnedContainer(spaceID: S, folderID: x.id), before: a.id))!
    check("4 folder into folder at 0", inside(n, x) == ["Y", "A", "B", "I"], "\(inside(n, x))")
    check("4 top lost it", top(n) == ["X"], "\(top(n))")
}

// 5. Move the last tab out of a folder to the top level above that folder.
do {
    let a = T("A"), f = F("F"), z = T("Z", folder: f.id)
    var m = Model(tabs: [a, z], folders: [f])            // top: A, F; F: Z
    m.folders[0].beforeTabID = nil
    let n = run(m, .tab(z.id), .pinned(topC, before: f.id))!
    check("5 last tab out, above folder", top(n) == ["A", "Z", "F"], "\(top(n))")
    check("5 folder empty", inside(n, f).isEmpty)
    check("5 tab top level", n.tab(id: z.id)?.folderID == nil)
}

// 6. Reorder two adjacent folders with no tabs between them.
do {
    let a = T("A"), b = T("B")
    let f = F("F", before: b.id), g = F("G", before: b.id)  // A, F, G, B
    let m = Model(tabs: [a, b], folders: [f, g])
    check("6 setup", top(m) == ["A", "F", "G", "B"], "\(top(m))")
    let n = run(m, .folder(g.id), .pinned(topC, before: f.id))!
    check("6 swap adjacent folders", top(n) == ["A", "G", "F", "B"], "\(top(n))")
    let down = run(n, .folder(g.id), .pinned(topC, before: b.id))!
    check("6 and back", top(down) == ["A", "F", "G", "B"], "\(top(down))")
    // Trailing folders, nil anchors.
    let p = F("P"), q = F("Q")
    let m2 = Model(tabs: [a], folders: [p, q])
    let n2 = run(m2, .folder(q.id), .pinned(topC, before: p.id))!
    check("6 trailing folders swap", top(n2) == ["A", "Q", "P"], "\(top(n2))")
}

// No-ops.
do {
    let a = T("A"), b = T("B"), c = T("C")
    let m = Model(tabs: [a, b, c], folders: [])
    check("noop on itself", m.reorder([S]).moving(.tab(b.id), to: .pinned(topC, before: b.id)) == nil)
    check("noop right below itself", m.reorder([S]).moving(.tab(b.id), to: .pinned(topC, before: c.id)) == nil)
    check("noop last to end", m.reorder([S]).moving(.tab(c.id), to: .pinned(topC, before: nil)) == nil)
}

// A folder can't go inside itself or its child.
do {
    let x = F("X"); let y = F("Y", parent: x.id); let a = T("A")
    let m = Model(tabs: [a], folders: [x, y])
    check("no folder into itself", m.reorder([S]).moving(.folder(x.id), to: .pinned(PinnedContainer(spaceID: S, folderID: x.id), before: nil)) == nil)
    check("no folder into its child", m.reorder([S]).moving(.folder(x.id), to: .pinned(PinnedContainer(spaceID: S, folderID: y.id), before: nil)) == nil)
}

// A Today tab dropped into Pinned is pinned; Today order of the rest is kept.
do {
    let a = T("A"), b = T("B"), t1 = T("t1", .today), t2 = T("t2", .today), t3 = T("t3", .today)
    let m = Model(tabs: [a, b, t1, t2, t3], folders: [])
    let n = run(m, .tab(t2.id), .pinned(topC, before: b.id))!
    check("today pinned at place", top(n) == ["A", "t2", "B"], "\(top(n))")
    check("today tier", n.tab(id: t2.id)?.tier == .pinned)
    check("today rest kept", n.tabs.filter { $0.tier == .today }.map(\.title) == ["t1", "t3"])
}

// A Pair moves as one line, from Today, pinning both.
do {
    let a = T("A"), b = T("B"), t1 = T("t1", .today), t2 = T("t2", .today)
    let pair = TabPair(tabIDs: [t2.id, t1.id]); names[pair.id] = "P"
    let m = Model(tabs: [a, b, t1, t2], folders: [], pairs: [pair])
    let line = PinnedLine.pair(pair.id, tabs: [t1.id, t2.id])
    let n = run(m, line, .pinned(topC, before: a.id))!
    check("pair to top", top(n) == ["P", "A", "B"], "\(top(n))")
    check("pair both pinned", n.tabs.filter { $0.tier == .pinned }.count == 4)
    // And down below B, into a folder at its head.
    let f = F("F")
    var m2 = n; m2.folders = [f]
    let n2 = run(m2, line, .pinned(PinnedContainer(spaceID: S, folderID: f.id), before: nil))!
    check("pair into folder", inside(n2, f) == ["P"] && top(n2) == ["A", "B", "F"], "\(top(n2)) \(inside(n2, f))")
}

// A tab from another Space moves to this one.
do {
    let a = T("A"), o = T("O", space: S2)
    let m = Model(tabs: [o, a], folders: [])
    let n = run(m, .tab(o.id), .pinned(topC, before: nil), spaces: [S2, S])!
    check("other space tab arrives", top(n) == ["A", "O"] && top(n, S2).isEmpty, "\(top(n))")
}

// Moving a tab that a folder was anchored to, to another container, keeps the folder in place.
do {
    let a = T("A"), b = T("B"), c = T("C")
    let f = F("F", before: b.id), g = F("G")      // A F B C G
    let m = Model(tabs: [a, b, c], folders: [f, g])
    let n = run(m, .tab(b.id), .pinned(PinnedContainer(spaceID: S, folderID: g.id), before: nil))!
    check("anchor tab leaves", top(n) == ["A", "F", "C", "G"] && inside(n, g) == ["B"], "\(top(n)) \(inside(n, g))")
}

// Folder down past a tab (Move down), and Move up for the first line of a folder.
do {
    let a = T("A"), b = T("B"), c = T("C")
    let f = F("F", before: b.id)                  // A F B C
    let m = Model(tabs: [a, b, c], folders: [f])
    let n = run(m, .folder(f.id), .pinned(topC, before: c.id))!
    check("folder down one", top(n) == ["A", "B", "F", "C"], "\(top(n))")
    let n2 = run(n, .folder(f.id), .pinned(topC, before: nil))!
    check("folder to the foot", top(n2) == ["A", "B", "C", "F"], "\(top(n2))")
}

// Essentials order.
do {
    let e1 = T("e1", .essential), e2 = T("e2", .essential), e3 = T("e3", .essential), a = T("A")
    let m = Model(tabs: [e1, e2, e3, a], folders: [])
    let n = run(m, .tab(e3.id), .essentials(before: e1.id))!
    check("essential to front", n.tabs.filter { $0.tier == .essential }.map(\.title) == ["e3", "e1", "e2"])
    let n2 = run(m, .tab(e1.id), .essentials(before: nil))!
    check("essential to end", n2.tabs.filter { $0.tier == .essential }.map(\.title) == ["e2", "e3", "e1"])
    check("essential noop", m.reorder([S]).moving(.tab(e1.id), to: .essentials(before: e2.id)) == nil)
    let f = F("F", before: a.id)
    var m3 = m; m3.folders = [f]                  // F A
    let n3 = run(m3, .tab(a.id), .essentials(before: e2.id))!
    check("pinned to essentials", n3.tabs.filter { $0.tier == .essential }.map(\.title) == ["e1", "A", "e2", "e3"]
          && n3.tab(id: a.id)?.spaceID == nil && top(n3) == ["F"], "\(top(n3))")
    check("folder can't be essential", m3.reorder([S]).moving(.folder(f.id), to: .essentials(before: nil)) == nil)
}

// Folders of other containers keep their slots; nested moves.
do {
    let x = F("X"), y = F("Y", parent: x.id), z = F("Z", parent: x.id), w = F("W")
    let a = T("A", folder: x.id)
    let m = Model(tabs: [a], folders: [x, y, w, z])            // top: X W; X: A Y Z
    let n = run(m, .folder(z.id), .pinned(PinnedContainer(spaceID: S, folderID: x.id), before: y.id))!
    check("nested swap", inside(n, x) == ["A", "Z", "Y"] && top(n) == ["X", "W"], "\(inside(n, x))")
    check("other slot kept", n.folders.firstIndex { $0.id == w.id } == 2)
    // Out to the top, between X and W.
    let n2 = run(n, .folder(y.id), .pinned(topC, before: w.id))!
    check("folder out of folder", top(n2) == ["X", "Y", "W"] && inside(n2, x) == ["A", "Z"], "\(top(n2))")
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
