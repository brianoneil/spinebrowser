import SwiftUI

/// Where a tab's speaker sits. A full row gives it the end of the line; a favicon on its own
/// wears it as a badge on its lower corner, so nothing around it moves.
enum SoundMetrics {
    /// The glyph's box in a row, the size of the row's ×.
    static let rowGlyph: CGFloat = 22
    /// What a finger or pointer can hit. Touch gets more than the glyph.
    static let rowTarget: CGFloat = Platform.isMac ? 22 : 32
    /// The room a row's title gives up while the speaker shows.
    static let rowRoom: CGFloat = 18
    static let badge: CGFloat = 15
    /// From a favicon's centre to the badge's.
    static let badgeOffset: CGFloat = 9

    /// From the row's trailing edge to the speaker's target, so the glyph centres on the room
    /// the title gave up. Beside the Mac's ×, it sits a step further in.
    static func rowTrailing(besideClose: Bool) -> CGFloat {
        if besideClose { return 31 }
        return SpineMetrics.rowInset + rowRoom / 2 - rowTarget / 2
    }
}

extension SoundMark {
    var symbol: String { self == .muted ? "speaker.slash.fill" : "speaker.wave.2.fill" }

    func action(_ title: String) -> String { self == .muted ? "Unmute \(title)" : "Mute \(title)" }
    var help: String { self == .muted ? "Unmute tab" : "Mute tab" }
}

/// The room a row's title gives up for the speaker. It goes in the row's line, after the title,
/// and takes no space while the tab is quiet.
struct TabSoundRoom: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store

    var body: some View {
        if store.media.mark(for: tab.id) != .none {
            Color.clear
                .frame(width: SoundMetrics.rowRoom, height: 1)
                .accessibilityHidden(true)
        }
    }
}

/// The speaker at the end of a tab's row: sound playing, or muted. Tap or click it to mute the
/// tab or let it play again.
struct TabSoundButton: View {
    let tab: BrowserTab
    let binding: SpaceBinding

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @State private var hovering = false

    var body: some View {
        let mark = store.media.mark(for: tab.id)
        ZStack {
            if mark != .none {
                Button {
                    store.media.toggleMute(tab.id)
                } label: {
                    Image(systemName: mark.symbol)
                        .font(.system(size: Platform.isMac ? 11 : 13, weight: .semibold))
                        .foregroundStyle(binding.secondary(p))
                        .frame(width: SoundMetrics.rowGlyph, height: SoundMetrics.rowGlyph)
                        .background(binding.ink(p).opacity(hovering ? 0.1 : 0), in: Circle())
                        .frame(width: SoundMetrics.rowTarget, height: SoundMetrics.rowTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .pointerHelp(mark.help)
                .accessibilityLabel(mark.action(tab.displayTitle))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: mark)
    }
}

/// The speaker as a badge on a favicon's lower corner, for tabs shown as an icon: Essentials,
/// Spines, the Rail and the halves of a Pair. `ground` is the surface the favicon sits on.
struct TabSoundBadge: View {
    let tab: BrowserTab
    let binding: SpaceBinding
    let ground: Color

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        let mark = store.media.mark(for: tab.id)
        ZStack {
            if mark != .none {
                Button {
                    store.media.toggleMute(tab.id)
                } label: {
                    Image(systemName: mark.symbol)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(binding.ink(p))
                        .frame(width: SoundMetrics.badge, height: SoundMetrics.badge)
                        .background(ground, in: Circle())
                        .padding(5)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pointerHelp(mark.help)
                .accessibilityLabel(mark.action(tab.displayTitle))
                .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .offset(x: SoundMetrics.badgeOffset, y: SoundMetrics.badgeOffset)
        .animation(.easeOut(duration: 0.15), value: mark)
    }
}

/// Mute and Picture in Picture in a tab's menu.
struct TabMediaMenu: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store

    var body: some View {
        let media = store.media
        let isMuted = media.isMuted(tab.id)
        Button(isMuted ? "Unmute tab" : "Mute tab", systemImage: isMuted ? "speaker.wave.2" : "speaker.slash") {
            media.toggleMute(tab.id)
        }
        if media.canPicture(tab.id) {
            Toggle("Picture in Picture", systemImage: "pip", isOn: pictureBinding(media, tab.id))
        }
    }
}

/// Mute Tab and Picture in Picture in the Tabs menu, for the focused tab.
struct TabMediaCommands: View {
    let store: BrowserStore?

    var body: some View {
        let tabID = store?.focusedTab.flatMap { $0.isBookmarklet ? nil : $0.id }
        let media = store?.media
        Divider()
        Button(tabID.map { media?.isMuted($0) ?? false } == true ? "Unmute Tab" : "Mute Tab") {
            if let tabID { media?.toggleMute(tabID) }
        }
        .disabled(tabID == nil)
        // The Mac has no Picture in Picture to offer, so its menu doesn't carry a dead item.
        if MediaCenter.offersPictureInPicture {
            if let media, let tabID {
                Toggle("Picture in Picture", isOn: pictureBinding(media, tabID))
                    .disabled(!media.canPicture(tabID))
            } else {
                Button("Picture in Picture") {}
                    .disabled(true)
            }
        }
    }
}

/// On while the tab's video is out in Picture in Picture. Flipping it sends the video out or home.
@MainActor
private func pictureBinding(_ media: MediaCenter, _ tabID: UUID) -> Binding<Bool> {
    Binding(
        get: { media.media(for: tabID).inPictureInPicture },
        set: { _ in media.togglePictureInPicture(tabID) }
    )
}

extension CommandModel {
    /// Adds Mute and Picture in Picture for the focused tab. While its page is playing, or has a
    /// video, they lead, so an empty bar offers them; otherwise Mute waits at the end for its name.
    static func withMedia(_ commands: [CommandResult], in store: BrowserStore) -> [CommandResult] {
        guard let tab = store.focusedTab, tab.url != nil, !tab.isBookmarklet else { return commands }
        let media = store.media
        let isMuted = media.isMuted(tab.id)
        let mute = CommandResult(
            id: "mute", kind: .mute(tab.id), title: isMuted ? "Unmute tab" : "Mute tab", subtitle: tab.displayTitle,
            symbol: isMuted ? "speaker.wave.2" : "speaker.slash", keywords: "sound audio silence"
        )
        var leading: [CommandResult] = []
        var trailing: [CommandResult] = []
        if media.mark(for: tab.id) != .none { leading.append(mute) } else { trailing.append(mute) }
        if media.canPicture(tab.id) {
            let isOut = media.media(for: tab.id).inPictureInPicture
            leading.append(CommandResult(
                id: "picture", kind: .pictureInPicture(tab.id), title: "Picture in Picture",
                subtitle: isOut ? "Bring the video back to its tab" : "Float the video over everything",
                symbol: isOut ? "pip.exit" : "pip.enter", keywords: "pip video"
            ))
        }
        return leading + commands + trailing
    }
}
