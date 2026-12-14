import Foundation
import Testing
@testable import SpineImport

struct MarkdownReaderTests {
    static let export = """
        # Home

        ## Favorites
        - https://mail.example.com/
        - [Chat](https://chat.example.com/)
        - https://home-only.example.com/
        - javascript:alert(1)
        - chrome://settings
        - just a note

        ## Reading
        - https://reading.example.com/

        ### Later
        - https://later.example.com/

        #### Much later
        - https://much-later.example.com/

        ### Empty

        ## Placeholder

        # Work

        ## Favorites
        - https://mail.example.com/
        - https://work-only.example.com/
        - https://chat.example.com/

        #
        ## Favorites
        * <https://mail.example.com/>
        1. https://chat.example.com/
        """

    let plan = ArcMarkdownReader.read(Self.export)

    @Test func aLinkInEverySpaceIsAFavorite() {
        #expect(plan.favorites(for: "Default").map(\.url) == ["https://mail.example.com/", "https://chat.example.com/"])
        #expect(plan.favorites(for: "Default")[1].title == "Chat")
    }

    @Test func theRestOfTheListIsTopLevelPinnedBeforeFolders() {
        let home = plan.spaces[0]
        #expect(Shape(home.items) == Shape([
            .tab(ImportTab(id: "", url: "https://home-only.example.com/")),
            .tab(ImportTab(id: "", url: "javascript:alert(1)")),
            .folder(ImportFolder(id: "", name: "Reading", items: [
                .tab(ImportTab(id: "", url: "https://reading.example.com/")),
                .folder(ImportFolder(id: "", name: "Later", items: [
                    .tab(ImportTab(id: "", url: "https://later.example.com/")),
                    .folder(ImportFolder(id: "", name: "Much later", items: [
                        .tab(ImportTab(id: "", url: "https://much-later.example.com/")),
                    ])),
                ])),
                .folder(ImportFolder(id: "", name: "Empty")),
            ])),
            .folder(ImportFolder(id: "", name: "Placeholder")),
        ]))
        #expect(plan.spaces[1].allTabs.map(\.url) == ["https://work-only.example.com/"])
        #expect(plan.spaces[2].items.isEmpty)
    }

    @Test func spacesAndNames() {
        #expect(plan.spaces.map(\.name) == ["Home", "Work", "Space 3"])
        #expect(plan.spaces.allSatisfy { $0.profile == "Default" && $0.emoji == nil })
        #expect(plan.profiles.map(\.directory) == ["Default"])
    }

    @Test func oddLinesAreCountedAndSchemesFiltered() {
        // "just a note" isn't a link; chrome:// is dropped without counting.
        #expect(plan.skipped == 1)
        #expect(!plan.spaces.flatMap(\.allTabs).contains { $0.url.hasPrefix("chrome:") })
    }

    @Test func idsAreStableAndUnique() {
        let again = ArcMarkdownReader.read(Self.export)
        #expect(again == plan)
        let ids = plan.spaces.map(\.id) + plan.spaces.flatMap(\.allTabs).map(\.id)
            + plan.spaces.flatMap(\.allFolders).map(\.id) + plan.favorites.flatMap(\.tabs).map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(plan.spaces[0].allFolders.map(\.id).contains("markdown:Home/Reading/Later"))
    }

    @Test func oneSpaceMakesEveryFavoritesLinkAFavorite() {
        let plan = ArcMarkdownReader.read("# Solo\n## Favorites\n- https://a.example.com/\n- https://b.example.com/\n")
        #expect(plan.favorites(for: "Default").count == 2)
        #expect(plan.spaces[0].items.isEmpty)
    }

    @Test func emptyAndGarbageInput() {
        #expect(ArcMarkdownReader.read("") == ImportPlan())
        #expect(ArcMarkdownReader.read("- https://a.example.com/\nhello").skipped == 1)
        #expect(ArcMarkdownReader.read("#nospace\n##also").spaces.isEmpty)
    }
}
