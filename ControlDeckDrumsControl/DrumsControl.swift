import AppIntents
import SwiftUI
import WidgetKit

@main
struct DrumsControlBundle: WidgetBundle {
    var body: some Widget { DrumsControl() }
}

/// A Control Center / Lock Screen / Action Button control that opens the drum kit.
struct DrumsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.paulmercur.ControlDeckDrums.open") {
            ControlWidgetButton(action: OpenDrumsIntent()) {
                Label("Drums", systemImage: "music.quarternote.3")
            }
        }
        .displayName("Open Drums")
        .description("Opens the drum kit.")
    }
}
