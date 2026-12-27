import RevenueCatUI
import SwiftUI

@main
struct SpinebrowserApp: App {
    @State private var library: Library
    @State private var pro: ProStore
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    /// Hears when a window is discarded, so a private window's session ends with it.
    @UIApplicationDelegateAdaptor(PrivateWindowAppDelegate.self) private var privateWindows
    #endif

    init() {
        let library = Library()
        let pro = ProStore()
        _library = State(initialValue: library)
        _pro = State(initialValue: pro)
        // Sync runs while it's on and paid for, windows or none. Pro lapsing stops it; local data stays.
        library.sync.follow { pro.isPro && (library.settings.syncsWithICloud || DebugFlags.forcesSync) }
        #if os(iOS)
        PrivateWindowAppDelegate.library = library
        #else
        MacCloseShortcut.install()
        #endif
    }

    var body: some Scene {
        // Each window carries its own id, so it comes back to the tabs it had.
        WindowGroup(for: UUID.self) { $windowID in
            BrowserWindow(windowID: $windowID)
                .environment(library)
                .environment(pro)
                // Day or Night overrides the system; Match system leaves it alone.
                .preferredColorScheme(library.settings.theme.colorScheme)
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.hiddenTitleBar)
        #endif
        .commands { BrowserCommands(library: library) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                library.sync.syncNow()
            } else {
                library.saveNow()
                library.sync.saveLedgerNow()
            }
        }

        // A private window, where there's room for a window of its own. Its value is its session's
        // id, and sessions live in memory: one the system puts back at launch finds none and closes.
        WindowGroup(id: PrivateWindow.sceneID, for: PrivateWindowID.self) { $windowID in
            PrivateWindow(windowID: $windowID)
                .environment(library)
                .environment(pro)
                .preferredColorScheme(library.settings.theme.colorScheme)
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        #endif
        // Links from other apps never make a private window.
        .handlesExternalEvents(matching: [])
    }
}

/// One window: its own place in the shared library.
struct BrowserWindow: View {
    @Binding var windowID: UUID?
    @Environment(Library.self) private var library
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: BrowserStore?
    /// A link that arrived before this window had its store, as on a cold launch.
    @State private var pendingLinks: [URL] = []

    var body: some View {
        ZStack {
            if let store {
                // iPhone shows one window at a time: a private window takes this one's place while
                // it's in front. This window's store is untouched, so it comes back as it was.
                let hosted = store.hostedPrivateSession
                let front = PrivateRules.front(hasPrivateWindow: hosted != nil, isInFront: hosted?.isInFront ?? false)
                let shown = front == .privateWindow ? hosted?.store ?? store : store
                RootView()
                    .environment(shown)
                    .focusedSceneValue(\.browser, shown)
                    .id(shown.id)
                    .transition(.opacity)
                    .modifier(PrivateCover(isPrivate: shown.isPrivate))
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .active { library.windowBecameActive(store.id) }
                    }
            } else {
                Palette(isDark: false, trueBlack: false).desk.ignoresSafeArea()
            }
        }
        .animation(.easeOut(duration: 0.25), value: store?.hostedPrivateSession?.isInFront)
        .privateWindowOpener()
        .onAppear {
            guard store == nil else { return }
            let id = windowID ?? UUID()
            if windowID == nil { windowID = id }
            let made = library.makeWindow(id: id)
            store = made
            pendingLinks.forEach(made.openIncoming)
            pendingLinks = []
        }
        // As the default browser, links tapped in other apps arrive here. An open window takes
        // them, rather than each link opening a window of its own.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onOpenURL(perform: receive)
        // A page handed off from another device.
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { receive(url) }
        }
    }

    private func receive(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return }
        if let store {
            store.openIncoming(url)
        } else {
            pendingLinks.append(url)
        }
    }
}

/// Hosts the layout and its controls: the system column on the Duo, the app's own bar on iPad.
struct RootView: View {
    @Environment(BrowserStore.self) private var store
    @Environment(ProStore.self) private var pro
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var store = store
        @Bindable var pro = pro
        // True black is a Pro feature: the setting stays saved, and applies only while Pro is active.
        let palette = Palette(
            isDark: colorScheme == .dark,
            trueBlack: store.settings.trueBlackAtNight && pro.isPro
        )
        NavigationStack {
            Group {
                #if os(iOS)
                if Platform.drawsOwnToolbar {
                    // iPad: no system column, so the layout draws its own bar.
                    layout(palette).toolbar(.hidden, for: .navigationBar)
                } else {
                    // With "Hide controls while reading" on, the page runs under the controls and the layout draws
                    // its own glass controls there, so they can follow a swipe. The system's step aside, and
                    // the status goes with the controls when they're swiped off.
                    layout(palette).toolbar { systemColumn(palette) }
                        .toolbarVisibility(store.columnRunsUnder ? .hidden : .automatic, for: .navigationBar, .bottomBar)
                        .statusBarHidden(store.columnRunsUnder && store.isColumnTucked)
                }
                #else
                layout(palette)
                #endif
            }
            // Settings take the whole display; the Spine and the page step aside.
            #if os(iOS)
            .navigationDestination(isPresented: $store.isSettingsOpen) { SettingsView() }
            #endif
        }
        .environment(\.palette, palette)
        .tint(palette.accent)
        #if os(macOS)
        .background(MacWindowConfigurator())
        .overlay(alignment: .topTrailing) {
            if store.isFindOpen {
                FindBar()
                    .environment(store)
                    .environment(\.palette, palette)
            }
        }
        #endif
        .sheet(item: Binding(
            get: { store.editingSpaceID.map(SpaceSheetID.init) },
            set: { store.editingSpaceID = $0?.id }
        )) { sheet in
            SpaceEditor(spaceID: sheet.id)
                .environment(store)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $store.isArchiveOpen) {
            ArchiveView()
                .environment(store)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $store.isHistoryOpen) {
            HistoryView()
                .environment(store)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $store.isDownloadsOpen) {
            DownloadsView()
                .environment(store)
                .environment(\.palette, palette)
        }
        #if os(macOS)
        .sheet(isPresented: $store.isSettingsOpen) {
            SettingsView()
                .environment(store)
                .environment(pro)
                .environment(\.palette, palette)
        }
        #endif
        // On the Mac, the import opened from Settings stacks on Settings' own sheet instead.
        .sheet(isPresented: Binding(
            get: { store.isImportOpen && !(Platform.isMac && store.isSettingsOpen) },
            set: { store.isImportOpen = $0 }
        )) {
            ImportSheet()
                .environment(store)
                .environment(\.palette, palette)
        }
        // The paywall's layout and products come from the RevenueCat dashboard.
        .sheet(isPresented: $pro.isPaywallOpen) {
            PaywallView(displayCloseButton: true)
                .onPurchaseCompleted { pro.received($0) }
                .onRestoreCompleted { pro.received($0) }
        }
        #if os(iOS)
        .presentCustomerCenter(isPresented: $pro.isCustomerCenterOpen)
        #endif
        .task {
            // Housekeeping: shelve expired Today tabs, give idle tabs' memory back.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                withAnimation(Motion.spring(reduce: reduceMotion)) { store.sweepArchive() }
                store.unloadIdleTabs()
            }
        }
        #if DEBUG
        // A task of its own: on iPhone the script outlives this view while a private window covers it.
        .task { if PrivateDebug.stagesOnce(store) { Task { await DebugFlags.stage(store) } } }
        #endif
        #if os(macOS) && DEBUG
        .task { await DebugSnapshot.captureAfterDelay() }
        #endif
    }
}

extension RootView {
    private func layout(_ palette: Palette) -> some View {
        GeometryReader { safe in
            OpenFlatLayout(insets: safe.safeAreaInsets)
                .ignoresSafeArea()
        }
        .background(palette.desk.ignoresSafeArea())
    }

    #if os(iOS)
    /// The Duo's system column: standard bar items, laid out by iOS. Back/forward, share and Pair
    /// up top; the Spine toggle and New tab at the foot.
    @ToolbarContentBuilder
    private func systemColumn(_ palette: Palette) -> some ToolbarContent {
        let spring = Motion.spring(reduce: reduceMotion)
        let runtime = store.focusedRuntime
        let focusedID = store.focusedPane.tabID
        ToolbarItemGroup(placement: .topBarLeading) {
            Button(store.paneAction("Back"), systemImage: "chevron.left") {
                withAnimation(spring) { store.goBack() }
            }
            .disabled(!store.canGoBack)
            .tint(palette.text)
            Button(store.paneAction("Forward"), systemImage: "chevron.right") {
                if let focusedID { store.engine.goForward(focusedID) }
            }
            .disabled(!runtime.canGoForward)
            .tint(palette.text)
        }

        ToolbarItem(placement: .topBarTrailing) {
            if let url = store.focusedTab.flatMap({ store.currentURL(for: $0) }) {
                ShareLink(item: url) { Label(store.paneAction("Share page"), systemImage: "square.and.arrow.up") }
                    .tint(palette.text)
            } else {
                Button("Share", systemImage: "square.and.arrow.up") {}.disabled(true)
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button(store.pairAction, systemImage: store.pairSymbol) {
                withAnimation(spring) { store.togglePair() }
            }
            .tint(store.isPair ? palette.accent : palette.text)
        }

        ToolbarItem(placement: .bottomBar) {
            Button(store.spineAction, systemImage: "sidebar.left") {
                withAnimation(spring) { store.cycleSpine() }
            }
            .tint(palette.text)
        }
        ToolbarSpacer(.fixed, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            // The one verdigris button.
            Button("New tab", systemImage: "plus") {
                withAnimation(spring) { _ = store.newTab() }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.accent)
        }
    }
    #endif
}
