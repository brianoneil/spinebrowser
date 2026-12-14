import Foundation
import Testing
@testable import SpineImport

struct SidebarReaderTests {
    let plan: ImportPlan

    init() throws {
        plan = try #require(ArcSidebarReader.read(try Fixture.data("HandMadeSidebar.json")))
    }

    var work: ImportSpace { plan.spaces[0] }

    @Test func spacesComeInSidebarOrderAndSkipLittleArc() {
        #expect(plan.spaces.map(\.name) == ["Work", "New Style", "Space 3", "Side", "Space 2"])
        #expect(plan.spaces.map(\.id) == ["s-work", "s-new", "s-untitled", "s-side", "s-side-untitled"])
        #expect(!plan.spaces.flatMap(\.allTabs).contains { $0.url.contains("little") })
    }

    @Test func untitledSpacesAreNumberedWithinTheirProfile() {
        #expect(plan.spaces[2].name == "Space 3")
        #expect(plan.spaces[2].profile == "Default")
        #expect(plan.spaces[4].name == "Space 2")
        #expect(plan.spaces[4].profile == "Profile 1")
        #expect(plan.spaces[4].items.isEmpty)
    }

    @Test func emojiAndThemeColour() {
        #expect(work.emoji == "💼")
        // Two visible base colours, red clamped from 1.2; the transparent one doesn't count.
        #expect(work.themeColor == ImportColor(red: 0.5, green: 0, blue: 0.5))
        // A numeric emoji code and no gradient: the palette's mid tone stands in.
        #expect(plan.spaces[1].emoji == "🚀")
        #expect(plan.spaces[1].themeColor == ImportColor(red: 0.2, green: 0.4, blue: 0.6))
        #expect(plan.spaces[2].emoji == nil)
        #expect(plan.spaces[2].themeColor == nil)
    }

    @Test func pinnedTreeKeepsOrderFoldersSplitsAndEmptyFolders() {
        let expected: [ImportItem] = [
            .tab(ImportTab(id: "t-named", url: "https://dash.example.com/home", title: "Dashboard - Example", customName: "My dashboard")),
            .split(ImportSplit(id: "split", tabs: [
                ImportTab(id: "split-left", url: "https://left.example.com/", title: "Left"),
                ImportTab(id: "split-right", url: "https://right.example.com/", title: "Right"),
            ])),
            .folder(ImportFolder(id: "folder-a", name: "Folder A", items: [
                .tab(ImportTab(id: "t-a1", url: "http://a1.example.com/", title: "A1")),
                .folder(ImportFolder(id: "folder-b", name: "Folder B", items: [
                    .tab(ImportTab(id: "t-b1", url: "https://b1.example.com/", title: "B1")),
                ])),
            ])),
            .tab(ImportTab(id: "t-js", url: "javascript:(function(){alert(document.title)})()", title: nil, customName: "Check headers")),
            .folder(ImportFolder(id: "folder-empty", name: "Empty on purpose", items: [])),
            .folder(ImportFolder(id: "loop", name: "Loop", items: [
                .folder(ImportFolder(id: "loop-child", name: "Loop child", items: [])),
            ])),
        ]
        #expect(work.items == expected)
    }

    @Test func customNamesStaySeparateFromPageTitles() {
        let named = work.allTabs[0]
        #expect(named.title == "Dashboard - Example")
        #expect(named.customName == "My dashboard")
        #expect(work.allTabs[1].customName == nil)
    }

    @Test func bookmarkletsSurviveAndBrowserPagesDont() {
        let urls = plan.spaces.flatMap(\.allTabs).map(\.url)
        #expect(urls.contains { $0.hasPrefix("javascript:") })
        #expect(work.allTabs.first { $0.isBookmarklet }?.id == "t-js")
        #expect(!urls.contains { $0.hasPrefix("chrome:") || $0.hasPrefix("about:") || $0.isEmpty })
    }

    @Test func newContainerIDsAndParentFallback() {
        // `s-new` lists only newContainerIDs, and its container has no childrenIds.
        #expect(plan.spaces[1].allTabs.map(\.id) == ["t-new-1", "t-new-2"])
    }

    @Test func unpinnedIsSkipped() {
        let urls = plan.spaces.flatMap(\.allTabs).map(\.url)
        #expect(!urls.contains { $0.contains("unpinned") })
    }

    @Test func favoritesPerProfile() {
        #expect(plan.favorites.map(\.profile) == ["Default", "Profile 1"])
        #expect(plan.favorites(for: "Default").map(\.url) == ["https://mail.example.com/", "https://chat.example.com/"])
        #expect(plan.favorites(for: "Default")[1].customName == "Chat")
        // The Profile 1 container has no childrenIds; its tab is found by parentID.
        #expect(plan.favorites(for: "Profile 1").map(\.url) == ["https://video.example.com/"])
        #expect(plan.profiles.map(\.directory) == ["Default", "Profile 1"])
    }

    @Test func oddInputIsCountedNotFatal() {
        // A missing child id, the cycle back to "loop", the easel, the tab with no URL,
        // and the item that isn't an object. Trailing keys and dropped schemes don't count.
        #expect(plan.skipped == 5)
    }

    @Test func depthIsCappedAt32() throws {
        // A chain of 40 folders, each inside the last.
        var items: [Any] = ["root", ["id": "root", "childrenIds": ["f1"], "data": ["itemContainer": [:]]]]
        for level in 1...40 {
            let child: [String] = level < 40 ? ["f\(level + 1)"] : []
            items += ["f\(level)", ["id": "f\(level)", "childrenIds": child, "title": "Level \(level)", "data": ["list": [:]]] as [String: Any]]
        }
        let root: [String: Any] = ["sidebar": ["containers": [
            ["global": [:]],
            ["spaces": ["s", ["id": "s", "title": "Deep", "containerIDs": ["pinned", "root"]]], "items": items],
        ]]]
        let plan = try #require(ArcSidebarReader.read(try JSONSerialization.data(withJSONObject: root)))
        var depth = 0
        var level = plan.spaces[0].items
        while case .folder(let folder)? = level.first {
            depth += 1
            level = folder.items
        }
        #expect(depth == ArcSidebarReader.maxDepth)
        #expect(plan.skipped == 1)
    }

    @Test func aSelfParentedItemDoesNotLoop() throws {
        let root: [String: Any] = ["sidebar": ["containers": [
            ["global": [:]],
            ["spaces": ["s", ["id": "s", "title": "Loop", "containerIDs": ["pinned", "root"]]],
             "items": [
                "root", ["id": "root", "data": ["itemContainer": [:]]],
                "a", ["id": "a", "parentID": "root", "title": "A", "data": ["list": [:]]],
                "b", ["id": "b", "parentID": "b", "title": "B", "data": ["list": [:]]],
                "c", ["id": "c", "parentID": "a", "childrenIds": ["a"], "title": "C", "data": ["list": [:]]],
             ]],
        ]]]
        let plan = try #require(ArcSidebarReader.read(try JSONSerialization.data(withJSONObject: root)))
        #expect(Shape(plan.spaces[0].items) == Shape([.folder(ImportFolder(id: "a", name: "A", items: [
            .folder(ImportFolder(id: "c", name: "C")),
        ]))]))
        #expect(plan.skipped == 1)
    }

    @Test func garbageDoesNotThrow() {
        #expect(ArcSidebarReader.read(Data("not json".utf8)) == nil)
        #expect(ArcSidebarReader.read(Data("[1,2,3]".utf8)) == nil)
        #expect(ArcSidebarReader.read(Data("{}".utf8)) == ImportPlan())
        let weird = #"{"sidebar":{"containers":[{"global":{}},{"spaces":[1,2,"x",null],"items":"nope","topAppsContainerIDs":[{"default":true},7]}]}}"#
        let plan = ArcSidebarReader.read(Data(weird.utf8))
        #expect(plan?.spaces.isEmpty == true)
        #expect(plan?.skipped == 3)
    }
}
