import SwiftUI

/// The Space editor's Profile row: which set of cookies and sign-ins this space's tabs use.
/// A menu picks Main or another profile, makes a new one, and renames or deletes the one in use.
/// A new or renamed profile is named in place, where the menu was.
struct SpaceProfileSection: View {
    let spaceID: UUID

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    /// The profile being named, and its name so far. The editor's sheet keeps this field on
    /// screen while it's open, so the draft lives here, as the space's own name does.
    @State private var namingID: UUID?
    @State private var draft = ""
    @State private var deleting: Profile?
    @FocusState private var isNaming: Bool

    private var library: Library { store.library }

    var body: some View {
        let currentID = library.profileID(forSpace: spaceID)
        let current = library.profiles.first { $0.id == currentID }
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Profile", color: p.textSecondary)
            if let namingID {
                nameField(namingID)
            } else {
                menu(current: current)
            }
            Text("A profile keeps its own sign-ins and cookies, so two spaces can sign in to two accounts at once. Switching reloads this space's tabs and starts their back history over.")
                .font(.footnote)
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .confirmationDialog(
            "Delete \(deleting?.name ?? "")?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { profile in
            Button("Delete profile", role: .destructive) { library.deleteProfile(profile.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its sign-ins, cookies and site data go for good. Spaces on it move to \(Profile.mainName) and reload there.")
        }
        .onDisappear(perform: commitName)
    }

    private func menu(current: Profile?) -> some View {
        Menu {
            Picker("Profile", selection: Binding(
                get: { library.profileID(forSpace: spaceID) },
                set: { library.setProfile($0, forSpace: spaceID) }
            )) {
                Text(Profile.mainName).tag(UUID?.none)
                ForEach(library.profiles) { profile in
                    Text(profile.name).tag(UUID?.some(profile.id))
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("New profile…", systemImage: "plus") {
                let made = library.addProfile(name: Profile.untitled)
                library.setProfile(made.id, forSpace: spaceID)
                beginNaming(made)
            }
            if let current {
                Button("Rename", systemImage: "pencil") { beginNaming(current) }
                Button("Delete profile…", systemImage: "trash", role: .destructive) { deleting = current }
            }
        } label: {
            HStack(spacing: 8) {
                Text(current?.name ?? Profile.mainName)
                    .font(.body)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(p.sunken, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Profile")
        .accessibilityValue(current?.name ?? Profile.mainName)
    }

    private func nameField(_ profileID: UUID) -> some View {
        TextField("Profile name", text: $draft)
            .font(.body)
            .foregroundStyle(p.text)
            .tint(p.accent)
            .focused($isNaming)
            .doneSubmitLabel()
            .onSubmit(commitName)
            .onKeyPress(.escape) {
                // Escape keeps the name the profile had.
                namingID = nil
                return .handled
            }
            .onChange(of: isNaming) { _, focused in
                if !focused { commitName() }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(p.sunken, in: Capsule())
            .accessibilityLabel("Profile name")
    }

    private func beginNaming(_ profile: Profile) {
        draft = profile.name
        namingID = profile.id
        // The field takes focus once it's on screen.
        Task { @MainActor in isNaming = true }
    }

    /// Return or tapping away keeps the name. An empty one keeps the old name.
    private func commitName() {
        guard let namingID else { return }
        library.renameProfile(namingID, to: draft)
        self.namingID = nil
    }
}
