import SwiftUI

/// Settings ▸ Developer: one switch, for the Web Inspector.
struct DeveloperSection: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        SettingsSection(title: "Developer") {
            ToggleRow(
                title: "Web Inspector",
                detail: Self.detail,
                isOn: store.settingBinding(\.allowsWebInspector)
            )
        }
    }

    private static var detail: String {
        #if os(macOS)
        "Right-click a page for Inspect Element. On a link, hold ⌥. Pages show in Safari's Develop menu too."
        #else
        "Pages show in Safari's Develop menu on a Mac this \(Platform.deviceName) is connected to."
        #endif
    }
}
