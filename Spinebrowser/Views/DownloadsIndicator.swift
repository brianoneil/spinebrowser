import SwiftUI

// The Spine's word on downloads. It shows while something is downloading, for a few seconds after
// it finishes, and after a failure until the list has been opened. The rest of the time it isn't
// there. Each shape of the Spine has its own form; all of them open the Downloads view.

/// Progress as a ring. With no size to measure against, a short arc goes round instead.
struct DownloadRing: View {
    let fraction: Double?
    let color: Color
    let track: Color
    var lineWidth: CGFloat = 2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth)
            if let fraction {
                Circle()
                    .trim(from: 0, to: max(0.03, fraction))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.25), value: fraction)
            } else {
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(turning && !reduceMotion ? 270 : -90))
                    .animation(reduceMotion ? nil : .linear(duration: 1.1).repeatForever(autoreverses: false), value: turning)
                    .onAppear { turning = true }
            }
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

extension DownloadsNotice {
    /// One file by its name, several by their number.
    var subject: String {
        count == 1 && !name.isEmpty ? name : "\(count) downloads"
    }

    /// The state in a word. A failure always gets its word.
    var word: String {
        switch kind {
        case .running:
            if failures > 0 { return "\(failures) failed" }
            return fraction.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? "Downloading"
        case .failed: return "Failed"
        case .finished: return "Downloaded"
        }
    }

    var hasFailure: Bool { kind == .failed || failures > 0 }

    var symbol: String {
        switch kind {
        case .running: "arrow.down"
        case .failed: "exclamationmark.triangle.fill"
        case .finished: "checkmark"
        }
    }

    var spoken: String {
        switch kind {
        case .running:
            let progress = fraction.map { ", \(Int(($0 * 100).rounded(.down))) percent" } ?? ""
            let failed = failures > 0 ? ". \(failures) failed" : ""
            return "Downloading \(subject)\(progress)\(failed). Show downloads"
        case .failed: return "\(subject) failed. Show downloads"
        case .finished: return "Downloaded \(subject). Show downloads"
        }
    }
}

/// The ring, tick or mark at the head of every form.
private struct NoticeMark: View {
    let notice: DownloadsNotice
    let ink: Color
    let track: Color
    var glyphSize: CGFloat = 12

    @Environment(\.palette) private var p

    var body: some View {
        ZStack {
            if notice.kind == .running {
                DownloadRing(fraction: notice.fraction, color: ink, track: track)
            }
            // Inside the ring the arrow is small; on its own the mark can take the room.
            Image(systemName: notice.symbol)
                .font(.system(size: notice.kind == .running ? glyphSize : glyphSize + 3, weight: .bold))
                .foregroundStyle(notice.kind == .failed ? p.danger : ink)
        }
    }
}

/// Sidebar: one quiet line above Search or command. The file, then how it's going.
struct DownloadsLine: View {
    let binding: SpaceBinding

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        let notice = store.downloads.notice
        ZStack {
            if let notice {
                Button {
                    store.showDownloads()
                } label: {
                    HStack(spacing: 8) {
                        NoticeMark(notice: notice, ink: binding.ink(p), track: binding.secondary(p).opacity(0.25), glyphSize: 8)
                            .frame(width: 18, height: 18)
                        Text(notice.subject)
                            .font(Typeface.footnote)
                            .foregroundStyle(binding.secondary(p))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(notice.word)
                            .font(Typeface.countdown)
                            .foregroundStyle(notice.hasFailure ? p.danger : binding.secondary(p))
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    .padding(.horizontal, SpineMetrics.rowInset)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerLift()
                .pointerHelp("Downloads (⇧⌘J)")
                .accessibilityLabel(notice.spoken)
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(.easeOut(duration: 0.3), value: notice?.kind)
    }
}

/// Spines and Rail: a disc at the foot of the strip, above ». A failure adds its word below.
struct DownloadsMark: View {
    let binding: SpaceBinding

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        let notice = store.downloads.notice
        ZStack {
            if let notice {
                Button {
                    store.showDownloads()
                } label: {
                    VStack(spacing: 3) {
                        NoticeMark(notice: notice, ink: binding.ink(p), track: binding.secondary(p).opacity(0.25))
                            .frame(width: 36, height: 36)
                            .background(binding.tint(p), in: Circle())
                        if notice.hasFailure {
                            Text("Failed")
                                .font(Typeface.countdown)
                                .foregroundStyle(p.danger)
                                .fixedSize()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerLift()
                .pointerHelp("Downloads (⇧⌘J)")
                .accessibilityLabel(notice.spoken)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.trailing, 6)
        .animation(.easeOut(duration: 0.3), value: notice?.kind)
    }
}

/// No Spine on screen (Hidden, the cover, a phone, a narrow window): a glass disc in the page's
/// lower corner, on the side the Spine comes in from. A failure widens it to carry its word.
struct DownloadsDisc: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    static let size: CGFloat = Platform.isMac ? 36 : 44

    var body: some View {
        let notice = store.downloads.notice
        ZStack {
            if let notice {
                Button {
                    store.showDownloads()
                } label: {
                    HStack(spacing: 6) {
                        NoticeMark(notice: notice, ink: p.text, track: p.line, glyphSize: Platform.isMac ? 12 : 14)
                            .padding(Platform.isMac ? 6 : 8)
                            .frame(width: Self.size, height: Self.size)
                        if notice.hasFailure {
                            Text(notice.kind == .failed ? "Download failed" : notice.word)
                                .font(Typeface.footnoteStrong)
                                .foregroundStyle(p.danger)
                                .fixedSize()
                                .padding(.trailing, 14)
                                .padding(.leading, -4)
                        }
                    }
                    .frame(height: Self.size)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Capsule())
                .pointerHelp("Downloads (⇧⌘J)")
                .accessibilityLabel(notice.spoken)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(.easeOut(duration: 0.3), value: notice?.kind)
    }
}
