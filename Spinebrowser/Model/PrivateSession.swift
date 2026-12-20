import Foundation
import Observation

/// One private window, for as long as it's open.
///
/// It has a `Library` of its own, made with `Library(privateOver:)`: one Space, its own tabs, its
/// own `WebEngine` on a data store that's never saved. Ordinary windows share a different library,
/// so nothing a private window holds is in a list they can reach, and nothing it does is saved,
/// synced or recorded. Closing the window ends the session and releases all of it.
///
/// On the Mac and iPad a session has a window of its own. An iPhone shows one window at a time,
/// so there the session takes the place of the ordinary window that opened it (`hostWindowID`),
/// which waits behind it untouched.
@MainActor
@Observable
final class PrivateSession: Identifiable {
    let id: UUID
    let library: Library
    let store: BrowserStore
    /// iPhone: the ordinary window this one covers. Nil where it has a window of its own.
    let hostWindowID: UUID?
    /// iPhone: in front of its host. A link from another app opens in the host and brings it forward;
    /// the private window waits behind until it's shown again or closed.
    var isInFront = true

    init(over ordinary: Library, hostWindowID: UUID?) {
        let id = UUID()
        let library = Library(privateOver: ordinary)
        self.id = id
        self.library = library
        store = library.makeWindow(id: id)
        self.hostWindowID = hostWindowID
    }

    /// Opens a window of its own for a session. Set by the windows on screen, and used where
    /// `opensWindows` holds; on iPhone a private window takes the ordinary one's place instead.
    static var openWindow: ((UUID) -> Void)?
}

/// What the private-window commands do. The command bar and the menu both send these.
enum PrivateWindowAction {
    /// A new private window, or on iPhone the one already waiting.
    case open
    /// Closes the private window: its tabs and its data go.
    case close
}

extension PrivateRules {
    /// What the window is called, in its Spine header and its title.
    static let name = "Private"
    /// The label over its one list of tabs.
    static let listLabel = "Open tabs"
    /// The cloth every private window wears, whatever the Spaces wear.
    static let binding = SpaceBinding.graphite
    /// What a fresh private page says: what the window keeps, and what it can't hide.
    static let promise = "Nothing you open here is kept: no history, no cookies, no archive. Sites and your network still see where you go."
}

extension BrowserStore {
    /// True for a private window. Nothing it opens is saved, synced or recorded: consult this
    /// before writing anything a window did to disk or sending it anywhere.
    var isPrivate: Bool { library.isPrivate }

    /// The library ordinary windows share, whichever kind of window this is.
    var ordinaryLibrary: Library { library.ordinary ?? library }

    /// This private window's session. Nil for an ordinary window.
    var privateSession: PrivateSession? {
        isPrivate ? ordinaryLibrary.privateSessions.first { $0.store === self } : nil
    }

    /// iPhone: the private window that took this ordinary window's place, in front or waiting behind.
    var hostedPrivateSession: PrivateSession? {
        library.privateSessions.first { $0.hostWindowID == id }
    }

    func perform(_ action: PrivateWindowAction) {
        switch action {
        case .open: openPrivateWindow()
        case .close: closePrivateWindow()
        }
    }

    /// Opens a private window. With room for more than one window it gets its own. On iPhone it
    /// takes this window's place; one already waiting behind comes back to the front instead.
    func openPrivateWindow() {
        let ordinary = ordinaryLibrary
        if PrivateSession.opensWindows {
            guard let open = PrivateSession.openWindow else { return }
            open(ordinary.beginPrivateSession().id)
        } else if !isPrivate {
            switch PrivateRules.entry(hasPrivateWindow: hostedPrivateSession != nil) {
            case .show: hostedPrivateSession?.isInFront = true
            case .open: ordinary.beginPrivateSession(hostedBy: id)
            }
        }
    }

    /// Closes this private window. Its tabs close and its data store goes; on iPhone the ordinary
    /// window comes back as it was.
    func closePrivateWindow() {
        guard let session = privateSession else { return }
        ordinaryLibrary.endPrivateSession(session.id)
    }

    /// A link arrived from another app while a private window covered this one. The link belongs
    /// here, so this window comes forward and the private one waits behind.
    func privateWindowStepsBehind() {
        hostedPrivateSession?.isInFront = false
    }

    /// Whether something dropped here came from a window on the other side of the private line:
    /// a tab or a link dragged out of a private window into an ordinary one, or the other way.
    var refusesDrop: Bool {
        let ordinary = ordinaryLibrary
        let others = ([ordinary] + ordinary.privateSessions.map(\.library)).filter { $0 !== library }
        let lastEnded = others.map(\.dragEndedAt).max().flatMap { $0 == .distantPast ? nil : $0 }
        return PrivateRules.refusesDrop(
            foreignDragInFlight: others.contains { $0.drag != nil },
            sinceForeignDragEnded: lastEnded.map { Date.now.timeIntervalSince($0) }
        )
    }
}
