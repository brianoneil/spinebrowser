import Foundation
import Testing
@testable import SpineImport

struct ArchiveReaderTests {
    static let archive = """
        {"version": 1, "items": [
          "a1", {"archivedAt": 818955000.0, "reason": "auto", "source": {"space": {"_0": "s-work"}},
                 "sidebarItem": {"id": "a1", "title": "Renamed", "data": {"tab": {"savedURL": "https://old.example.com/", "savedTitle": "Old page"}}}},
          "a2", {"archivedAt": 818000000, "reason": "manual", "source": {"littleArc": {}},
                 "sidebarItem": {"id": "a2", "title": null, "data": {"tab": {"savedURL": "https://little.example.com/", "savedTitle": "Little"}}}},
          "a3", {"archivedAt": 1, "reason": "sideways", "source": {"unknown": {}},
                 "sidebarItem": {"id": "a3", "data": {"tab": {"savedURL": "arc://boost", "savedTitle": "Boost"}}}},
          "a4", {"reason": "auto", "sidebarItem": {"id": "a4", "data": {"list": {}}}},
          "a5"
        ]}
        """

    @Test func archivedTabs() throws {
        let part = try #require(ArcArchiveReader.read(Data(Self.archive.utf8)))
        #expect(part.value == [
            ImportArchivedTab(id: "a1", url: "https://old.example.com/", title: "Old page", customName: "Renamed",
                              archivedAt: HistoryReaderTests.reference, spaceID: "s-work", reason: .automatic),
            ImportArchivedTab(id: "a2", url: "https://little.example.com/", title: "Little",
                              archivedAt: Date(timeIntervalSinceReferenceDate: 818_000_000), reason: .manual),
        ])
        // a3 is an arc:// URL, dropped quietly; a4 isn't a tab.
        #expect(part.skipped == 1)
        #expect(ArcArchiveReader.read(Data("nope".utf8)) == nil)
    }
}

struct LinkRoutingReaderTests {
    @Test func rules() throws {
        let json = """
            {"version": 1, "defaultDestination": {"littleArc": {"_0": {"mostRecent": {}}}}, "rules": [
              {"id": "r1", "destination": {"space": {"_0": {"mostRecent": {}}}},
               "sourceComponents": [{"id": "c1", "componentType": {"urlMatch": {"_0": {"contains": {}}, "_1": "meet.google.com"}}}]},
              {"id": "r2", "destination": {"space": {"_0": {"specific": {"_0": "s-work"}}}},
               "sourceComponents": [{"id": "c2", "componentType": {"urlMatch": {"_0": {"contains": {}}, "_1": "github.com"}}}]},
              {"id": "r3", "destination": {"littleArc": {}},
               "sourceComponents": [{"id": "c3", "componentType": {"urlMatch": {"_1": "docs.example.com", "_0": {"contains": {}}}}}]},
              {"id": "r4", "destination": {"space": {"_0": {"mostRecent": {}}}},
               "sourceComponents": [{"id": "c4", "componentType": {"sourceApp": {"_0": "com.tinyspeck.slackmacgap"}}}]},
              {"id": "r5", "sourceComponents": []}
            ]}
            """
        let part = try #require(ArcLinkRoutingReader.read(Data(json.utf8)))
        #expect(part.value == [
            ImportLinkRule(id: "r1", match: "meet.google.com", destination: .mostRecentSpace),
            ImportLinkRule(id: "r2", match: "github.com", destination: .space("s-work")),
            ImportLinkRule(id: "r3", match: "docs.example.com", destination: .littleArc),
        ])
        // r4 matches on the source app; r5 has no destination.
        #expect(part.skipped == 2)
    }
}

struct PreferencesReaderTests {
    @Test func searchEngineHost() {
        func host(_ json: String) -> String? { ChromiumPreferencesReader.searchEngineHost(preferences: Data(json.utf8)) }
        #expect(host(#"{"default_search_provider_data": {"mirrored_template_url_data": {"url": "{google:baseURL}search?q={searchTerms}&{google:RLZ}", "keyword": "google.com"}}}"#) == "google.com")
        #expect(host(#"{"default_search_provider_data": {"template_url_data": {"url": "https://duckduckgo.com/?q={searchTerms}"}}}"#) == "duckduckgo.com")
        #expect(host(#"{"default_search_provider_data": {"template_url_data": {"url": "https://www.bing.com/search?q={searchTerms}&form={bing:form}"}}}"#) == "bing.com")
        #expect(host(#"{"default_search_provider_data": {"template_url_data": {"keyword": "kagi.com"}}}"#) == "kagi.com")
        // No explicit default: Chromium's is Google.
        #expect(host(#"{"browser": {}}"#) == "google.com")
        #expect(host("garbage") == nil)
    }

    @Test func profileNames() {
        let json = #"{"profile": {"info_cache": {"Default": {"name": "Your Arc"}, "Profile 2": {"name": " "}}}}"#
        #expect(ChromiumPreferencesReader.profileNames(localState: Data(json.utf8)) == ["Default": "Your Arc"])
    }
}

struct ExtensionsReaderTests {
    @Test func extensionsWithLocalizedNamesNewestVersionAndNoBuiltIns() throws {
        let folder = try TempFolder()
        let proton = "ghmbeldphafepmbegfdlkpapadhbakde"
        let raindrop = "ldgfbffkinooeloadekpmfoklnobpien"
        let builtIn = "mhjfbmdgcfjbbpaeojofohoefgiehjai"
        let broken = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        try folder.write("Extensions/\(proton)/1.9.0_0/manifest.json", #"{"name": "Old", "version": "1.9.0"}"#)
        try folder.write("Extensions/\(proton)/1.45.0_0/manifest.json",
                         #"{"name": "__MSG_appName__", "default_locale": "fr", "version": "1.45.0"}"#)
        try folder.write("Extensions/\(proton)/1.45.0_0/_locales/fr/messages.json", #"{"APPNAME": {"message": "Proton Pass"}}"#)
        try folder.write("Extensions/\(raindrop)/6.8.7_0/manifest.json", #"{"name": "Raindrop.io", "version": "6.8.7"}"#)
        try folder.write("Extensions/\(builtIn)/1.0_0/manifest.json", #"{"name": "PDF Viewer", "version": "1"}"#)
        try folder.write("Extensions/\(broken)/1.0_0/manifest.json", "{")
        try folder.write("Extensions/Temp/keep", "")
        let prefs = try folder.write("Secure Preferences", #"{"extensions": {"settings": {"\#(builtIn)": {"location": 5}, "\#(raindrop)": {"location": 1}}}}"#)

        let part = try #require(ArcExtensionsReader.read(
            extensionsFolder: folder.url.appendingPathComponent("Extensions"),
            preferences: [prefs, folder.url.appendingPathComponent("Missing")],
            profile: "Default"
        ))
        #expect(part.value == [
            ImportExtension(id: proton, name: "Proton Pass", version: "1.45.0"),
            ImportExtension(id: raindrop, name: "Raindrop.io", version: "6.8.7"),
        ])
        #expect(part.skipped == 1)
        #expect(part.value[0].webStoreURL.absoluteString == "https://chromewebstore.google.com/detail/\(proton)")
    }
}

struct ArcFolderTests {
    @Test func readsEverythingFromArcsFolder() throws {
        let arc = try TempFolder()
        try arc.write("StorableSidebar.json", try Fixture.data("HandMadeSidebar.json"))
        try arc.write("StorableArchiveItems.json", ArchiveReaderTests.archive)
        try arc.write("StorableLinkRouting.json",
                      #"{"rules": [{"id": "r1", "destination": {"space": {"_0": {"mostRecent": {}}}}, "sourceComponents": [{"componentType": {"urlMatch": {"_0": {"contains": {}}, "_1": "meet.google.com"}}}]}]}"#)
        try arc.write("User Data/Local State", #"{"profile": {"info_cache": {"Default": {"name": "Your Arc"}, "Profile 3": {"name": "Spare"}}}}"#)
        try arc.write("User Data/Default/Preferences",
                      #"{"default_search_provider_data": {"template_url_data": {"url": "https://www.ecosia.org/search?q={searchTerms}"}}}"#)
        try arc.write("User Data/Default/Extensions/ghmbeldphafepmbegfdlkpapadhbakde/1.0_0/manifest.json", #"{"name": "Proton Pass", "version": "1.0"}"#)
        var history = HistoryBuilder()
        let now = chromiumTime(HistoryReaderTests.reference)
        history.pages = [.init(url: "https://visited.example.com/", title: "Visited", visitCount: 2, lastVisit: now, visits: [now - 1_000_000, now])]
        try history.write(to: arc.url.appendingPathComponent("User Data/Default/History"))
        // A second local profile with its own history.
        try history.write(to: {
            let url = arc.url.appendingPathComponent("User Data/Profile 3/History")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return url
        }())

        let plan = ArcImport.plan(arcFolder: arc.url)
        #expect(plan.spaces.count == 5)
        #expect(plan.favorites(for: "Default").count == 2)
        #expect(plan.profiles == [
            ImportProfile(directory: "Default", name: "Your Arc"),
            ImportProfile(directory: "Profile 1"),
            ImportProfile(directory: "Profile 3", name: "Spare"),
        ])
        #expect(plan.visits.count == 2)
        #expect(Set(plan.visits.map(\.profile)) == ["Default", "Profile 3"])
        #expect(plan.visits.first?.recentVisits.count == 2)
        #expect(plan.archive.count == 2)
        #expect(plan.extensions.map(\.name) == ["Proton Pass"])
        #expect(plan.searchEngineHost == "ecosia.org")
        #expect(plan.linkRules.map(\.match) == ["meet.google.com"])
        // 5 from the sidebar, 1 from the archive.
        #expect(plan.skipped == 6)
        #expect(plan.unreadableFiles.isEmpty)
    }

    @Test func aMissingOrBrokenFileCostsOnlyItsPart() throws {
        let arc = try TempFolder()
        try arc.write("StorableSidebar.json", "{ broken")
        try arc.write("StorableArchiveItems.json", ArchiveReaderTests.archive)
        let plan = ArcImport.plan(arcFolder: arc.url)
        #expect(plan.spaces.isEmpty)
        #expect(plan.archive.count == 2)
        #expect(plan.unreadableFiles == ["StorableSidebar.json"])
        #expect(plan.searchEngineHost == nil)

        let nothing = ArcImport.plan(arcFolder: arc.url.appendingPathComponent("nowhere"))
        #expect(nothing == ImportPlan())
        #expect(nothing.isEmpty)
    }

    @Test func aPickedFileIsToldApartByContent() throws {
        let folder = try TempFolder()
        let json = try folder.write("sidebar.json", try Fixture.data("HandMadeSidebar.json"))
        let markdown = try folder.write("export.md", try Fixture.text("ScrubbedExport.md"))
        let junk = try folder.write("junk.txt", "hello")
        #expect(ArcImport.plan(file: json).spaces.count == 5)
        #expect(ArcImport.plan(file: markdown).spaces.count == 4)
        #expect(ArcImport.plan(file: junk).unreadableFiles == ["junk.txt"])
    }

    @Test func urlRules() {
        #expect(ImportURL.normalized("  https://a.example.com/x  ") == "https://a.example.com/x")
        #expect(ImportURL.normalized("HTTP://A.example.com") == "HTTP://A.example.com")
        #expect(ImportURL.normalized("javascript:void(0)") == "javascript:void(0)")
        #expect(ImportURL.normalized("https://a.example.com/a b")?.hasSuffix("a%20b") == true)
        for dropped in ["chrome://settings", "arc://boost", "about:blank", "file:///etc/hosts", "", "   ",
                        "javascript:", "https://", "mailto:a@example.com", "example.com"] {
            #expect(ImportURL.normalized(dropped) == nil, "\(dropped)")
        }
        #expect(ImportURL.normalized(nil) == nil)
    }
}

/// Reads the real Arc folder on this Mac and prints counts only. Off unless
/// SPINE_IMPORT_REAL_ARC=1, so it never runs in CI or leaks anything into a fixture.
struct RealArcSmokeTest {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPINE_IMPORT_REAL_ARC"] == "1"))
    func realFolderCounts() {
        let plan = ArcImport.plan(arcFolder: ArcImport.defaultFolder)
        let tabs = plan.spaces.flatMap(\.allTabs)
        print("""
            REAL ARC: spaces \(plan.spaces.count), favorites \(plan.favorites.map { "\($0.profile)=\($0.tabs.count)" }), \
            pinned \(tabs.count), folders \(plan.spaces.flatMap(\.allFolders).count), \
            named \(tabs.filter { $0.customName != nil }.count), visits \(plan.visits.count), \
            visit rows \(plan.visits.map(\.visitCount).reduce(0, +)), \
            archive \(plan.archive.count) (auto \(plan.archive.filter { $0.reason == .automatic }.count)), \
            extensions \(plan.extensions.map(\.name)), search \(plan.searchEngineHost ?? "nil"), \
            rules \(plan.linkRules.map(\.match)), profiles \(plan.profiles), skipped \(plan.skipped), \
            unreadable \(plan.unreadableFiles)
            """)
        #expect(plan.spaces.count > 0)
    }
}
