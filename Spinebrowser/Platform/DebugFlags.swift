import Foundation

/// Test-only switches, read from the environment or from launch arguments (`-SPINE_SYNC 1`).
/// Release builds ignore them all.
enum DebugFlags {
    /// SPINE_PROFILE=B keeps state, history and the sync ledger in their own folder under its own
    /// device id, so two copies of the Mac app sync with each other like two devices.
    static var profile: String? {
        #if DEBUG
        value("SPINE_PROFILE").flatMap { $0.isEmpty ? nil : $0 }
        #else
        nil
        #endif
    }

    /// The folder in Application Support that holds this install's files.
    static var dataFolder: String { profile.map { "Spinebrowser-\($0)" } ?? "Spinebrowser" }

    /// SPINE_FORCE_PRO=1 unlocks Pro without a purchase.
    static var forcesPro: Bool { flag("SPINE_FORCE_PRO") }

    /// SPINE_SYNC=1 turns sync on without a trip to Settings.
    static var forcesSync: Bool { flag("SPINE_SYNC") }

    private static func value(_ name: String) -> String? {
        ProcessInfo.processInfo.environment[name] ?? UserDefaults.standard.string(forKey: name)
    }

    private static func flag(_ name: String) -> Bool {
        #if DEBUG
        value(name) == "1"
        #else
        false
        #endif
    }
}
