import Foundation

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("ok   \(label)") } else { failures += 1; print("FAIL \(label) \(detail())") }
}

let work = UUID(), home = UUID()
let base = Date(timeIntervalSince1970: 1_000)

func tab(
    _ address: String?, space: UUID? = work, tier: TabTier = .today, at offset: TimeInterval = 0,
    bookmarklet: Bool = false
) -> TabReuse.Candidate {
    TabReuse.Candidate(
        id: UUID(), url: address.flatMap(URL.init(string:)), tier: tier, spaceID: space,
        lastActiveAt: base.addingTimeInterval(offset), isBookmarklet: bookmarklet
    )
}

func find(_ url: String, in tabs: [TabReuse.Candidate], besides excluded: UUID? = nil, space: UUID = work) -> TabReuse.Candidate? {
    TabReuse.existingTab(for: URL(string: url)!, in: space, besides: excluded, among: tabs)
}

// MARK: Matching

do {
    let open = tab("https://example.com/docs")
    let found = find("https://example.com/docs", in: [open])
    check("same page in this Space", found?.id == open.id)
    check("fragment doesn't count", find("https://example.com/docs#install", in: [open])?.id == open.id)
    check("query counts", find("https://example.com/docs?page=2", in: [open]) == nil)
    let root = tab("https://example.com/")
    check("a bare host is the same as its root", find("https://example.com", in: [root])?.id == root.id)
    check("host case doesn't count", find("https://EXAMPLE.com/", in: [root])?.id == root.id)
    check("scheme counts", find("http://example.com/docs", in: [open]) == nil)
    check("other Space is left alone", find("https://example.com/docs", in: [open], space: home) == nil)
    let essential = tab("https://example.com/docs", space: nil, tier: .essential)
    check("an Essential shows in every Space", find("https://example.com/docs", in: [essential], space: home)?.id == essential.id)
    check("the tab you're in is left out", find("https://example.com/docs", in: [open], besides: open.id) == nil)
    check("a non-web address never matches", find("javascript:void(0)", in: [open]) == nil)
    let script = tab("https://example.com/docs", bookmarklet: true)
    check("a bookmarklet never matches", find("https://example.com/docs", in: [script]) == nil)
}

// MARK: Choosing

do {
    let older = tab("https://example.com/docs", at: 1)
    let newer = tab("https://example.com/docs", at: 5)
    check("the newest used tab wins", find("https://example.com/docs", in: [older, newer])?.id == newer.id)
    check("newest wins regardless of order", find("https://example.com/docs", in: [newer, older])?.id == newer.id)
    let other = tab("https://example.com/other")
    check("a different page doesn't count", find("https://example.com/docs", in: [other]) == nil)
}

// MARK: Copy modifier

check("plain click reuses", !TabReuse.opensCopy(command: false, middleButton: false))
check("Command-click opens a copy", TabReuse.opensCopy(command: true, middleButton: false))
check("middle-click opens a copy", TabReuse.opensCopy(command: false, middleButton: true))

if failures > 0 {
    print("\(failures) failed")
    exit(1)
}
print("all passed")
