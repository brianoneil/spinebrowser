import Foundation
import Testing
@testable import SpineImport

/// Brian's Arc, scrubbed: the real tree and Markdown export with every URL, title and
/// tab name replaced (see Tests/Support/scrub-arc-fixtures.py).
struct ScrubbedArcTests {
    let json: ImportPlan
    let markdown: ImportPlan

    init() throws {
        json = try #require(ArcSidebarReader.read(try Fixture.data("ScrubbedSidebar.json")))
        markdown = ArcMarkdownReader.read(try Fixture.text("ScrubbedExport.md"))
    }

    @Test func countsMatchTheImportPlanDoc() {
        #expect(json.spaces.map(\.name) == ["Personal", "Money", "Treks", "BrainIvy"])
        #expect(json.spaces.map(\.emoji) == ["🧠", "💰", "🥾", "💼"])
        #expect(json.favorites(for: "Default").count == 3)
        #expect(json.favorites(for: "Profile 1").count == 3)
        let pinned = json.spaces.flatMap(\.allTabs)
        let folders = json.spaces.flatMap(\.allFolders)
        #expect(pinned.count == 36)
        #expect(folders.count == 8)
        #expect(folders.filter(\.items.isEmpty).map(\.name).sorted() == ["Pull Requests", "Trek - 2024"])
        #expect(pinned.filter { $0.customName != nil }.count == 20)
        #expect(pinned.filter(\.isBookmarklet).count == 1)
        #expect(json.skipped == 0)
    }

    @Test func foldersNestTwoLevelsDeep() throws {
        let personal = json.spaces[0]
        let treks = try #require(personal.allFolders.first { $0.name == "Treks" })
        #expect(treks.items.compactMap { item -> String? in
            if case .folder(let folder) = item { return folder.name }
            return nil
        } == ["Trek - 2026", "Trek - 2025", "Trek - 2023", "Trek - 2024", "Future treks"])
        #expect(treks.items.flatMap(\.allFolders).allSatisfy { $0.items.allSatisfy { if case .folder = $0 { false } else { true } } })
    }

    @Test func themeColoursComeThroughForThreeSpaces() {
        #expect(json.spaces.map { $0.themeColor != nil } == [true, true, true, false])
        // Money's gradient is teal: green and blue well above red.
        if let money = json.spaces[1].themeColor {
            #expect(money.green > 0.8 && money.blue > 0.7 && money.red < 0.3)
        }
    }

    /// "Same" here means what the Markdown can carry. The export puts each level's loose tabs
    /// before its folders, so the comparison drops Arc's interleaving and compares, at every
    /// level, the tab URLs in order and the folders in order (by name, recursively).
    /// Favorites compare as the default profile's URLs in order. Names, emoji and colours
    /// aren't in the export and aren't compared.
    @Test func markdownAndJSONAgree() {
        #expect(markdown.favorites(for: "Default").map(\.url) == json.favorites(for: "Default").map(\.url))
        #expect(markdown.spaces.map(\.name) == json.spaces.map(\.name))
        for (md, arc) in zip(markdown.spaces, json.spaces) {
            #expect(Shape(md.items) == Shape(arc.items), "Space \(arc.name)")
        }
        #expect(markdown.spaces.flatMap(\.allTabs).count == 36)
        #expect(markdown.spaces.flatMap(\.allFolders).count == 8)
        #expect(markdown.skipped == 0)
    }

    @Test func interleavingIsWhatTheMarkdownLoses() {
        // Personal's Pinned list in Arc mixes tabs and folders; the export can't.
        let kinds = json.spaces[0].items.map { if case .folder = $0 { "folder" } else { "tab" } }
        let sorted = kinds.filter { $0 == "tab" } + kinds.filter { $0 == "folder" }
        #expect(Set(kinds) == ["tab", "folder"])
        #expect(markdown.spaces[0].items.map { if case .folder = $0 { "folder" } else { "tab" } } == sorted)
    }
}
