import AppIntents

/// Opens the app to the drum kit. Used by the Action Button, either as the "Open Drums" control
/// (in the Control extension, so this file belongs to both targets) or as an App Shortcut.
struct OpenDrumsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Drums"
    static let description = IntentDescription("Opens the drum kit.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult { .result() }
}
