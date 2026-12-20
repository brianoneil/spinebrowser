import SwiftUI
#if os(iOS)
import QuickLook
#endif

extension BrowserStore {
    var downloads: DownloadStore { library.downloads }

    /// Runs a stopped download again, in a web view on the profile it first used.
    func retryDownload(_ id: UUID) {
        downloads.retry(id, engine: engine, profiles: Set(library.profiles.map(\.id)))
    }

    /// The list, from the Spine or a command. An overlay Sidebar steps out of the way first.
    func showDownloads() {
        isSidebarOverlayOpen = false
        isCommandBarOpen = false
        isDownloadsOpen = true
    }
}

/// Every file saved from the web. Grouped by day, searchable, newest first; running downloads
/// show their progress in place.
struct DownloadsView: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @State private var query = ""
    #if os(iOS)
    @State private var preview: URL?
    #endif

    private var groups: [(day: Date, items: [DownloadItem])] {
        store.downloads.list.groups { item in
            query.isEmpty || CommandModel.score(query, item.fileName + " " + (item.site ?? "")) != nil
        }
    }

    private static let whereFilesGo = Platform.isMac
        ? "Files save to your Downloads folder."
        : "Files save to Spine’s Downloads folder, in the Files app."

    var body: some View {
        let downloads = store.downloads
        let hasFinished = downloads.list.items.contains { !$0.isRunning }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Downloads")
                    .font(.system(.largeTitle, design: .serif).weight(.semibold))
                    .foregroundStyle(p.text)
                Spacer()
                Button("Done") { store.isDownloadsOpen = false }
                    .buttonStyle(.plain)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(p.accent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                // Said in place for a few seconds after Clear list.
                Text(downloads.justCleared ? "Cleared. Your files stay where they are." : Self.whereFilesGo)
                    .font(Typeface.row)
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if hasFinished {
                    Button("Clear list") { downloads.clearFinished() }
                        .buttonStyle(.plain)
                        .font(Typeface.footnoteStrong)
                        .foregroundStyle(p.accent)
                        .pointerHelp("Empties this list. Your files stay where they are.")
                        .accessibilityHint("Empties this list. Your files stay where they are.")
                }
            }
            .frame(minHeight: 32)
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .animation(.easeOut(duration: 0.2), value: downloads.justCleared)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .bold)).foregroundStyle(p.textSecondary)
                TextField("Search downloads", text: $query)
                    .textFieldStyle(.plain)
                    .font(Typeface.row)
                    .foregroundStyle(p.text)
                    .noAutocapitalization()
                    .autocorrectionDisabled()
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 14)
            .background(p.sunken, in: Capsule())
            .padding(.horizontal, 24)
            .padding(.top, 16)

            if groups.isEmpty {
                VStack(spacing: 6) {
                    Text(query.isEmpty ? "Nothing downloaded yet" : "No matches")
                        .font(.headline)
                        .foregroundStyle(p.text)
                    Text(query.isEmpty ? "Files you save from the web show up here." : "Try a shorter search.")
                        .font(Typeface.row)
                        .foregroundStyle(p.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groups, id: \.day) { group in
                            SectionLabel(text: Self.dayLabel(group.day), color: p.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 18)
                                .padding(.bottom, 6)
                            ForEach(group.items) { item in
                                DownloadRow(item: item, isMissing: downloads.missing.contains(item.id)) { open(item) }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 540, minHeight: 420, idealHeight: 580)
        #endif
        .background(p.page)
        #if os(iOS)
        .quickLookPreview($preview)
        #endif
        .onAppear {
            downloads.markSeen()
            downloads.refreshMissing()
        }
        // A failure that lands while the list is open has been seen too.
        .onChange(of: downloads.unseenFailures) { _, _ in downloads.markSeen() }
        // Files get moved in Finder or the Files app while the list sits open.
        .onReceive(NotificationCenter.default.publisher(for: Platform.appDidBecomeActive)) { _ in
            downloads.refreshMissing()
        }
    }

    /// Today, Yesterday, then the date. The year shows once it isn't this one.
    static func dayLabel(_ day: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let sameYear = calendar.isDate(day, equalTo: now, toGranularity: .year)
        return day.formatted(sameYear ? .dateTime.weekday(.wide).month(.wide).day() : .dateTime.month(.wide).day().year())
    }

    /// The Mac hands the file to its default app; iPhone and iPad look at it in place.
    private func open(_ item: DownloadItem) {
        #if os(macOS)
        store.downloads.open(item)
        #else
        store.downloads.refreshMissing()
        if store.downloads.hasFile(item) { preview = store.downloads.fileURL(for: item) }
        #endif
    }
}

/// One download: what it is, where it came from, how it's going, and what you can do with it.
private struct DownloadRow: View {
    let item: DownloadItem
    let isMissing: Bool
    let open: () -> Void

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    private var downloads: DownloadStore { store.downloads }
    private var canOpen: Bool { item.state == .done && !isMissing }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 10) {
                    glyph.frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.fileName)
                            .font(Typeface.row)
                            .foregroundStyle(canOpen || item.isRunning ? p.text : p.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        detail
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Not `disabled`, which would grey a running download's name.
            .allowsHitTesting(canOpen)
            .accessibilityLabel("\(item.fileName), \(spokenStatus)")
            .accessibilityHint(canOpen ? "Opens the file" : "")
            .accessibilityRemoveTraits(canOpen ? [] : .isButton)

            action
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for \(item.fileName)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 2)
        .overlay(alignment: .bottomLeading) {
            if item.isRunning {
                DownloadBar(fraction: item.fraction)
                    .padding(.leading, 40)
                    .padding(.trailing, 10)
            }
        }
        .contextMenu { actions }
    }

    // MARK: Parts

    @ViewBuilder
    private var glyph: some View {
        switch item.state {
        case .running:
            DownloadRing(fraction: item.fraction, color: p.accent, track: p.line).frame(width: 16, height: 16)
        case .done:
            Image(systemName: isMissing ? "questionmark.folder" : "doc")
                .font(.system(size: 15))
                .foregroundStyle(isMissing ? p.textTertiary : p.textSecondary)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14)).foregroundStyle(p.danger)
        case .cancelled:
            Image(systemName: "xmark.circle").font(.system(size: 15)).foregroundStyle(p.textTertiary)
        }
    }

    /// The site, then how it stands. A failure's reason is in madder, in words.
    private var detail: some View {
        let lead = item.site.map { "\($0) · " } ?? ""
        let state = Text(status).foregroundStyle(item.state == .failed ? p.danger : p.textSecondary)
        return Text("\(Text(lead).foregroundStyle(p.textSecondary))\(state)")
            .font(Typeface.footnote)
            .monospacedDigit()
            .lineLimit(1)
    }

    private var status: String {
        switch item.state {
        case .running:
            let got = Self.size(item.bytesReceived)
            return item.bytesTotal.map { "\(got) of \(Self.size($0))" } ?? "\(got) so far"
        case .done:
            return isMissing ? "Moved or deleted" : Self.size(item.bytesTotal ?? item.bytesReceived)
        case .failed:
            return item.failure ?? DownloadFailure.generic
        case .cancelled:
            return "Cancelled"
        }
    }

    private var spokenStatus: String {
        switch item.state {
        case .running: "downloading, \(status)"
        case .done: isMissing ? "moved or deleted" : "downloaded, \(status)"
        case .failed: "failed. \(status)"
        case .cancelled: "cancelled"
        }
    }

    private static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
    }

    /// What Try again does, by its right name.
    private var retryLabel: String {
        if downloads.resumable.contains(item.id) { return "Resume" }
        return item.state == .failed ? "Try again" : "Download again"
    }

    /// The one thing you're most likely to want, beside the row.
    @ViewBuilder
    private var action: some View {
        if item.isRunning {
            Button {
                downloads.cancel(item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(p.sunken, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerHelp("Cancel")
            .accessibilityLabel("Cancel \(item.fileName)")
        } else if canOpen {
            word("Open", action: open)
        } else if downloads.canRetry(item) {
            word(retryLabel) { store.retryDownload(item.id) }
        }
    }

    private func word(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(Typeface.footnoteStrong)
                .foregroundStyle(p.accent)
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) \(item.fileName)")
    }

    /// Everything a row can do, for the menu and for a right-click or long press.
    @ViewBuilder
    private var actions: some View {
        if canOpen {
            Button("Open", systemImage: "arrow.up.forward.square", action: open)
            #if os(macOS)
            Button("Show in Finder", systemImage: "folder") { downloads.showInFinder(item) }
            #else
            ShareLink(item: downloads.fileURL(for: item)) { Label("Share…", systemImage: "square.and.arrow.up") }
            #endif
        }
        if item.isRunning {
            Button("Cancel", systemImage: "xmark") { downloads.cancel(item.id) }
        } else if !canOpen, downloads.canRetry(item) {
            Button(retryLabel, systemImage: "arrow.clockwise") { store.retryDownload(item.id) }
        }
        if let url = item.sourceURL {
            Button("Copy link", systemImage: "link") { Clipboard.copy(url) }
        }
        if !item.isRunning {
            Divider()
            Button("Remove from list", systemImage: "minus.circle") { downloads.remove(item.id) }
        }
    }
}

/// A running download's progress along the foot of its row. With no size to measure against,
/// the whole bar breathes instead.
private struct DownloadBar: View {
    let fraction: Double?
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(p.line)
                if let fraction {
                    Capsule()
                        .fill(p.accent)
                        .frame(width: max(4, geo.size.width * fraction))
                        .animation(.easeOut(duration: 0.25), value: fraction)
                } else {
                    Capsule()
                        .fill(p.accent)
                        .opacity(reduceMotion ? 0.5 : (dim ? 0.25 : 0.8))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: dim)
                        .onAppear { dim = true }
                }
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}
