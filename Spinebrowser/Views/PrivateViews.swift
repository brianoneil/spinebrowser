import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension PrivateSession {
    /// Whether a private window gets a window of its own: the Mac and iPad. An iPhone shows one
    /// window, so there it takes the ordinary window's place. The iPhone Duo reports that it
    /// supports multiple scenes, but a second scene there can't be closed from the app and leaves
    /// a blank screen behind, so it goes by the idiom, not by that flag.
    static var opensWindows: Bool {
        #if DEBUG
        if PrivateDebug.forcesInPlace { return false }
        #endif
        #if os(macOS)
        return true
        #else
        return UIDevice.current.userInterfaceIdiom == .pad && UIApplication.shared.supportsMultipleScenes
        #endif
    }
}

// A private window is built from the Spine's own parts. It wears the graphite cloth, says
// "Private" where a Space would say its name, and lists its tabs in one list.

// MARK: The window

/// The value a private window's scene carries: its session's id. A type of its own, so the system
/// never mistakes a private window for an ordinary one when it puts windows back.
struct PrivateWindowID: Codable, Hashable {
    var id: UUID
}

/// A private window on the Mac and iPad, where it's a window of its own. On iPhone the ordinary
/// window's `BrowserWindow` shows the private session in its place instead.
struct PrivateWindow: View {
    static let sceneID = "private"

    @Binding var windowID: PrivateWindowID?
    @Environment(Library.self) private var library
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let session = windowID.flatMap { id in library.privateSessions.first { $0.id == id.id } }
        ZStack {
            if let session {
                RootView()
                    .environment(session.store)
                    .focusedSceneValue(\.browser, session.store)
                    .background(PrivateWindowWatcher(sessionID: session.id, library: library))
                    .navigationTitle(PrivateRules.name)
                    .modifier(PrivateCover(isPrivate: true))
            } else {
                // No session behind it: one the system put back at launch, or one just closed.
                // Sessions live in memory, so there's nothing to show and the window goes.
                Palette(isDark: false, trueBlack: false).desk.ignoresSafeArea()
                    .onAppear {
                        guard !PrivateRules.keepsRestoredWindow(sessionIsAlive: false), let windowID else { return }
                        dismissWindow(id: Self.sceneID, value: windowID)
                    }
            }
        }
        // Links from other apps and Handoff never land here.
        .handlesExternalEvents(preferring: [], allowing: [])
        .privateWindowOpener()
    }
}

/// iOS keeps a picture of each window for the app switcher, and keeps it on disk. A private window
/// covers itself the moment it leaves the front, so that picture shows cloth and a word, not a page.
struct PrivateCover: ViewModifier {
    let isPrivate: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        #if os(iOS)
        content.overlay {
            if isPrivate, scenePhase != .active {
                let p = Palette(isDark: colorScheme == .dark, trueBlack: false)
                let binding = PrivateRules.binding
                ZStack {
                    LinearGradient(colors: [binding.tint(p), binding.deep(p)], startPoint: .top, endPoint: .bottom)
                    Text(PrivateRules.name)
                        .font(Typeface.spaceTitle)
                        .foregroundStyle(binding.ink(p))
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
        #else
        content
        #endif
    }
}

extension View {
    /// Tells `PrivateSession` how to open a window of its own, where there's room for more than one.
    func privateWindowOpener() -> some View { modifier(PrivateWindowOpener()) }
}

private struct PrivateWindowOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            PrivateSession.openWindow = { id in openWindow(id: PrivateWindow.sceneID, value: PrivateWindowID(id: id)) }
        }
    }
}

/// Ends a private window's session when its window closes for good.
#if os(macOS)
private struct PrivateWindowWatcher: NSViewRepresentable {
    let sessionID: UUID
    let library: Library

    final class Coordinator {
        var observer: NSObjectProtocol?
        deinit { observer.map(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        DispatchQueue.main.async { [library, sessionID] in
            guard let window = view.window else { return }
            // The title bar is hidden; the title still names the window in the Window menu and Mission Control.
            window.title = PrivateRules.name
            // A private window isn't put back at the next launch.
            window.isRestorable = PrivateRules.leaves(.restoredWindow, isPrivate: true)
            coordinator.observer = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                MainActor.assumeIsolated { library.endPrivateSession(sessionID) }
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
#else
private struct PrivateWindowWatcher: UIViewRepresentable {
    let sessionID: UUID
    let library: Library

    func makeUIView(context: Context) -> UIView {
        let view = WatcherView()
        view.sessionID = sessionID
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    /// Notes which scene shows the session, so the app delegate can end it when the scene is discarded.
    private final class WatcherView: UIView {
        var sessionID: UUID?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene, let sessionID else { return }
            PrivateWindowAppDelegate.sessions[scene.session.persistentIdentifier] = sessionID
        }
    }
}

/// iPad: a window swiped away in the app switcher is discarded without its views hearing of it.
/// The app delegate does hear, and ends the private session that window showed. A scene the
/// system only disconnects to save memory keeps its session, and finds it again when it returns.
final class PrivateWindowAppDelegate: NSObject, UIApplicationDelegate {
    /// The private session each scene shows, by the scene session's identifier.
    @MainActor static var sessions: [String: UUID] = [:]
    @MainActor static weak var library: Library?

    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        for discarded in sceneSessions {
            guard let sessionID = Self.sessions.removeValue(forKey: discarded.persistentIdentifier) else { continue }
            Self.library?.endPrivateSession(sessionID)
        }
    }
}
#endif

// MARK: The menu

/// File ▸ New Private Window (⇧⌘N), beside New Window. On iPhone, with a keyboard, the same
/// shortcut opens the private window in place of the ordinary one.
struct PrivateWindowCommands: View {
    let store: BrowserStore?
    let library: Library?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New Private Window") {
            if PrivateSession.opensWindows, let library {
                // Works with no window open to ask, as on the Mac with every window closed.
                let session = library.beginPrivateSession()
                openWindow(id: PrivateWindow.sceneID, value: PrivateWindowID(id: session.id))
            } else {
                store?.openPrivateWindow()
            }
        }
        .keyboardShortcut("n", modifiers: [.command, .shift])
        .disabled(PrivateSession.opensWindows ? library == nil : store?.isPrivate ?? true)
    }
}

// MARK: The command bar

@MainActor
enum PrivateCommands {
    /// The private-window commands for this window: open one, go back to one waiting, or close this one.
    static func results(in store: BrowserStore) -> [CommandResult] {
        var results: [CommandResult] = []
        let opensWindows = PrivateSession.opensWindows
        if opensWindows || !store.isPrivate {
            let isWaiting = !opensWindows && store.hostedPrivateSession != nil
            results.append(CommandResult(
                id: "private-window", kind: .privateWindow(.open),
                title: isWaiting ? "Back to the Private Window" : "New Private Window",
                subtitle: isWaiting ? "Its tabs are as you left them" : "Nothing you open in it is kept",
                symbol: "rectangle.dashed", keywords: "incognito private browsing"
            ))
        }
        if store.isPrivate {
            results.append(CommandResult(
                id: "close-private", kind: .privateWindow(.close), title: "Close the Private Window",
                subtitle: "Its tabs close and its cookies go", symbol: "xmark", keywords: "leave private browsing incognito"
            ))
        }
        return results
    }
}

// MARK: The Spine

/// Where a Space's name and bindings sit, a private window says what it is and offers the way out.
struct PrivateHeader: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let binding = PrivateRules.binding
        HStack {
            Text(PrivateRules.name)
                .font(Typeface.spaceTitle)
                .foregroundStyle(binding.ink(p))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button {
                withAnimation(Motion.spring(reduce: reduceMotion)) { store.closePrivateWindow() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: Platform.isMac ? 9 : 11, weight: .bold))
                    .foregroundStyle(binding.secondary(p))
                    .frame(width: Platform.isMac ? 22 : 28, height: Platform.isMac ? 22 : 28)
                    .background(binding.ink(p).opacity(0.1), in: Circle())
                    // A full-size target around a small mark.
                    .padding(8)
                    .contentShape(Rectangle())
                    .padding(-8)
            }
            .buttonStyle(.plain)
            .pointerLift()
            .pointerHelp("Close the private window")
            .accessibilityLabel("Close the private window")
        }
        .padding(.horizontal, 4)
        .frame(height: 28)
        .contextMenu { PrivateWindowMenu() }
    }
}

/// The strip has no room for the word, so the Space's mark gives way to a plain graphite one.
/// The address pill and the bar carry "Private" at this width.
struct PrivateStripMark: View {
    @Environment(\.palette) private var p

    var body: some View {
        let binding = PrivateRules.binding
        let ink = binding.ink(p)
        Circle()
            .strokeBorder(ink, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            .frame(width: 31, height: 31)
            .contentShape(Rectangle())
            .contextMenu { PrivateWindowMenu() }
            .padding(.trailing, 6)
            .accessibilityElement()
            .accessibilityLabel("Private window")
    }
}

/// Long-press the header or the strip's mark: the way out.
struct PrivateWindowMenu: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        Button("Close the Private Window", systemImage: "xmark", role: .destructive) { store.closePrivateWindow() }
    }
}

/// Long-press a tab in a private window: name, pair, close. Nothing here is pinned, filed or moved.
struct PrivateTabMenu: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store

    var body: some View {
        if store.canRename(tab) {
            Button("Rename", systemImage: "pencil") { store.beginRenamingTab(tab.id) }
            if tab.customTitle != nil {
                Button("Use the page’s title", systemImage: "arrow.uturn.backward") {
                    store.library.setCustomTitle(nil, for: tab.id)
                }
            }
        }
        if store.isPair {
            Button("Open on the left", systemImage: "rectangle.lefthalf.inset.filled") { store.place(tab.id, inPane: 0) }
            Button("Open on the right", systemImage: "rectangle.righthalf.inset.filled") { store.place(tab.id, inPane: 1) }
        } else if store.focusedPane.tabID != tab.id {
            Button("Pair with current tab", systemImage: "rectangle.split.2x1") { store.openPair(with: tab.id) }
        }
        Divider()
        TabLinkItems(tab: tab)
        TabMediaMenu(tab: tab)
        Divider()
        Button("Close tab", systemImage: "xmark", role: .destructive) { store.close(tab.id) }
    }
}

// MARK: The mark

/// "Private", set as the command bar sets a Space's name: caps on the binding's cloth. It sits in
/// the address pill and the bar, so the window says what it is with the Spine hidden.
struct PrivateMark: View {
    @Environment(\.palette) private var p

    var body: some View {
        let binding = PrivateRules.binding
        Text(PrivateRules.name.uppercased())
            .font(Typeface.sectionLabel)
            .tracking(0.66)
            .foregroundStyle(binding.ink(p))
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(binding.deep(p), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .fixedSize()
            .accessibilityLabel("Private window")
    }
}
