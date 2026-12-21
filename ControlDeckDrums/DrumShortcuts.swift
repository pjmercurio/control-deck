import AppIntents

/// Makes "Open Drums" available in Shortcuts, Siri and Settings → Action Button → Shortcut
/// without setting anything up.
struct DrumShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenDrumsIntent(),
                    phrases: ["Open drums in \(.applicationName)", "Play drums in \(.applicationName)"],
                    shortTitle: "Open Drums",
                    systemImageName: "music.quarternote.3")
    }
}
