#if DEBUG
import Foundation
import WebKit
import os

/// Test-only: `SPINE_STAGE=profiles` proves profiles keep their cookies apart. It makes two
/// profiles, puts two Spaces on them, sets a cookie in one page and reads every store back, then
/// switches a Space's profile, moves a tab across, deletes both profiles and checks their stores
/// went. Main is WebKit's default store, shared with any other copy of the app, so the probe never
/// writes to it and logs only how many cookies it holds. Lines go to the unified log and to
/// `tmp/spine-profiles-probe.log` in the app's container.
@MainActor
enum ProfileProbe {
    private static let log = Logger(subsystem: "Spinebrowser", category: "Profiles")
    private static let file = FileManager.default.temporaryDirectory.appendingPathComponent("spine-profiles-probe.log")
    private static let page = URL(string: "https://example.com/")!

    /// Keeps a deleted profile's page alive, so its store stays in use until the app is killed.
    private static var held: WKWebView?

    static func run(_ store: BrowserStore, mode: String = "") async {
        if mode == "leave" || mode == "check" { return await quitMidRemoval(store, mode: mode) }
        try? FileManager.default.removeItem(at: file)
        let library = store.library
        let engine = library.engine

        func say(_ line: String) {
            log.notice("\(line, privacy: .public)")
            let stamped = line + "\n"
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data(stamped.utf8))
                try? handle.close()
            } else {
                try? Data(stamped.utf8).write(to: file)
            }
        }
        func name(_ id: UUID?) -> String { library.profileName(id) }
        func storeName(_ view: WKWebView?) -> String {
            guard let view else { return "no view" }
            return view.configuration.websiteDataStore.identifier.map { name($0) } ?? Profile.mainName
        }
        func probeCookies(_ profileID: UUID?) async -> [String] {
            await engine.dataStore(for: profileID).httpCookieStore.allCookies()
                .filter { $0.domain.hasSuffix("example.com") }.map { "\($0.name)=\($0.value)" }.sorted()
        }
        func mainKeys() async -> Set<String> {
            Set(await engine.dataStore(for: nil).httpCookieStore.allCookies().map { "\($0.domain)|\($0.name)" })
        }
        func pageCookie(_ tabID: UUID) async -> String {
            guard let view = engine.loadedView(tabID) else { return "no view" }
            return ((try? await view.evaluateJavaScript("document.cookie")) as? String).map { "\"\($0)\"" } ?? "unreadable"
        }
        func waitLoaded(_ tabID: UUID) async {
            for _ in 0..<60 {
                if let state = library.runtime[tabID], !state.isLoading, state.currentURL != nil { return }
                try? await Task.sleep(for: .milliseconds(250))
            }
            say("  (timed out waiting for the page)")
        }
        func open(in spaceID: UUID) async -> UUID {
            store.switchSpace(to: spaceID)
            let tab = store.newTab(url: page)
            store.isCommandBarOpen = false
            _ = engine.webView(for: tab.id)
            await waitLoaded(tab.id)
            return tab.id
        }
        func identifiers() async -> Set<UUID> { Set(await WKWebsiteDataStore.allDataStoreIdentifiers) }

        say("== Profiles probe")
        let leftover = await identifiers()
        say("stores on disk at start: \(leftover.count)")
        // Stores a probe run left behind. No profile of this test folder owns them.
        for id in leftover where !library.profiles.contains(where: { $0.id == id }) {
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: id)
                say("  removed leftover store \(id)")
            } catch {
                say("  leftover store \(id) not removed: \(error)")
            }
        }
        let mainBefore = await mainKeys()
        say("Main holds \(mainBefore.count) cookies; example.com there: \(await probeCookies(nil))")

        guard let work = library.spaces.first(where: { $0.name == "Work" }),
              let personal = library.spaces.first(where: { $0.name == "Personal" }),
              let lab = library.addSpace(name: "Probe", emoji: "🧪") else {
            say("FAIL: needs the seeded Personal and Work spaces")
            return
        }
        let a = library.addProfile(name: "Probe A")
        let b = library.addProfile(name: "Probe B")
        do {
            // Scoped, so nothing here keeps A's store alive when it's deleted.
            let main = engine.pageConfiguration(for: nil)
            let copy = engine.pageConfiguration(for: a.id)
            say("A's configuration shares Main's content controller: \(copy.userContentController === main.userContentController), extension controller: \(copy.webExtensionController === main.webExtensionController), own store: \(copy.websiteDataStore !== main.websiteDataStore)")
        }

        library.setProfile(a.id, forSpace: work.id)
        library.setProfile(b.id, forSpace: lab.id)
        say("Work on \(name(library.profileID(forSpace: work.id))), Probe on \(name(library.profileID(forSpace: lab.id))), Personal on \(name(library.profileID(forSpace: personal.id)))")

        let workTab = await open(in: work.id)
        let labTab = await open(in: lab.id)
        say("Work tab's page runs on \(storeName(engine.loadedView(workTab))); Probe tab's on \(storeName(engine.loadedView(labTab)))")

        _ = try? await engine.loadedView(workTab)?.evaluateJavaScript("document.cookie = 'spine_probe=A; max-age=600; path=/'")
        try? await Task.sleep(for: .milliseconds(600))
        let inA = await probeCookies(a.id), inB = await probeCookies(b.id), inMain = await probeCookies(nil)
        say("after setting spine_probe in Work's page: A \(inA), B \(inB), Main \(inMain)")
        say("pages read: Work \(await pageCookie(workTab)), Probe \(await pageCookie(labTab))")
        say(inA.contains("spine_probe=A") && inB.isEmpty && !inMain.contains("spine_probe=A")
            ? "PASS: only A has the cookie" : "FAIL: the cookie leaked or never landed")

        let glance = Glance(url: page, sourceTabID: workTab)
        say("a Glance from the Work tab runs on \(storeName(engine.glanceView(for: glance)))")
        engine.releaseGlance(glance.id)
        if let essential = library.tabs.first(where: { $0.tier == .essential }) {
            say("an Essential (\(essential.displayTitle)) would run on \(name(library.profileID(for: essential)))")
        }

        do {
            // Scoped, so the views held here can't keep a store in use when it's deleted.
            // Shown, so the host on screen has to rebuild it.
            store.switchSpace(to: work.id)
            store.select(workTab)
            let viewBefore = engine.loadedView(workTab)
            let generation = library.webGeneration
            library.setProfile(b.id, forSpace: work.id)
            let viewAfter = engine.webView(for: workTab)
            await waitLoaded(workTab)
            say("Work switched to B: new web view \(viewAfter !== viewBefore), on \(storeName(viewAfter)), hosts rebuilt \(library.webGeneration != generation), at \(viewAfter?.url?.absoluteString ?? "-"), page reads \(await pageCookie(workTab))")
            let readsEmpty = await pageCookie(workTab) == "\"\""
            say(storeName(viewAfter) == "Probe B" && readsEmpty ? "PASS: Work reloaded under B, without A's cookie" : "FAIL: Work didn't move to B")

            library.move(labTab, toSpace: personal.id)
            let moved = engine.webView(for: labTab)
            await waitLoaded(labTab)
            say("Probe tab moved to Personal: runs on \(storeName(moved))")

        }

        let onDiskBefore = await identifiers()
        say("A on disk before delete: \(onDiskBefore.contains(a.id)), B: \(onDiskBefore.contains(b.id))")
        library.deleteProfile(a.id)
        library.deleteProfile(b.id)
        say("after delete: profiles left \(library.profiles.count), Work on \(name(library.profileID(forSpace: work.id))), Work's page on \(storeName(engine.webView(for: workTab)))")
        var onDisk = await identifiers()
        for _ in 0..<80 where onDisk.contains(a.id) || onDisk.contains(b.id) {
            try? await Task.sleep(for: .milliseconds(250))
            onDisk = await identifiers()
        }
        for id in [a.id, b.id] where onDisk.contains(id) {
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: id)
                say("  direct remove of \(name(id)) store worked")
            } catch {
                say("  direct remove failed: \(error)")
            }
        }
        onDisk = await identifiers()
        say("A on disk after delete: \(onDisk.contains(a.id)), B: \(onDisk.contains(b.id))")
        say(!onDisk.contains(a.id) && !onDisk.contains(b.id) ? "PASS: deleted profiles' stores are gone" : "FAIL: a store is still on disk")

        store.close(workTab)
        store.close(labTab)
        library.deleteSpace(lab.id)
        let mainAfter = await mainKeys()
        let missing = mainBefore.subtracting(mainAfter)
        say("Main holds \(mainAfter.count) cookies, \(missing.count) of the \(mainBefore.count) it had are missing; example.com there: \(await probeCookies(nil))")
        say(missing.isEmpty ? "PASS: Main kept every cookie it had" : "FAIL: Main lost cookies")
        say("== done")
    }

    /// `leave` deletes a profile while one of its pages is still held, so WebKit keeps refusing,
    /// and waits to be killed. `check`, run next, shows launch removed the store.
    private static func quitMidRemoval(_ store: BrowserStore, mode: String) async {
        let library = store.library
        let engine = library.engine
        func say(_ line: String) {
            log.notice("\(line, privacy: .public)")
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (old + line + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        let key = "\(DebugFlags.dataFolder).profileStoresToRemove"
        if mode == "check" {
            try? await Task.sleep(for: .seconds(2))
            say("== check: stores on disk \(await WKWebsiteDataStore.allDataStoreIdentifiers.map(\.uuidString)), still to remove \(UserDefaults.standard.stringArray(forKey: key) ?? [])")
            return
        }
        try? FileManager.default.removeItem(at: file)
        guard let work = library.spaces.first(where: { $0.name == "Work" }) else { return }
        let profile = library.addProfile(name: "Probe Leftover")
        library.setProfile(profile.id, forSpace: work.id)
        store.switchSpace(to: work.id)
        let tab = store.newTab(url: page)
        store.isCommandBarOpen = false
        held = engine.webView(for: tab.id)
        try? await Task.sleep(for: .seconds(3))
        library.deleteProfile(profile.id)
        try? await Task.sleep(for: .seconds(1))
        say("== leave: deleted \(profile.id.uuidString) with a page held; on disk \(await WKWebsiteDataStore.allDataStoreIdentifiers.contains(profile.id)), still to remove \(UserDefaults.standard.stringArray(forKey: key) ?? [])")
    }
}
#endif
