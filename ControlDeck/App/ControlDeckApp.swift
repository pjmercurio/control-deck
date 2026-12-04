import SwiftUI

@main
struct ControlDeckApp: App {
    @StateObject private var audio = AudioController()
    @StateObject private var displays = DisplayController()
    @StateObject private var keyboard = KeyboardBacklightController()
    @StateObject private var router = AudioRouter()
    @StateObject private var mics = MicRouter()
    @StateObject private var input = InputController()
    @StateObject private var temps = TempMonitor.shared
    @AppStorage("cpuTempInMenuBar") private var cpuTempInMenuBar = false
    @AppStorage("menuBarIcon") private var icon: MenuBarIcon = .capsules
    @AppStorage("menuBarIconSize") private var iconSize: Double = 18
    @StateObject private var batteryStatus = BatteryStatusMonitor()
    @AppStorage("showBatteryItem") private var showBatteryItem = true
    @AppStorage("batteryShowsPercent") private var batteryShowsPercent = true
    @AppStorage("batteryIconStyle") private var batteryStyle: BatteryIconStyle = .glass
    @AppStorage("batteryIconSize") private var batteryIconSize: Double = 18

    init() {
        PanelCoordinator.shared.start()
    }

    var body: some Scene {
        MenuBarExtra {
            ControlPanelView()
                .environmentObject(audio)
                .environmentObject(displays)
                .environmentObject(keyboard)
                .environmentObject(router)
                .environmentObject(mics)
                .environmentObject(input)
                .environmentObject(temps)
        } label: {
            let base = icon.image(levels: icon.showsLiveLevels ? liveChannels.map(\.value) : nil,
                                  kinds: liveChannels.map(\.kind), size: iconSize)
            let parts = menuBarParts(base)
            Image(nsImage: MenuBarComposer.compose(parts, spacing: 6 * iconSize / 18,
                                                   height: parts.map(\.size.height).max() ?? CGFloat(iconSize)))
        }
        .menuBarExtraStyle(.window)

    }

    /// Main icon, then the CPU thermometer and the battery when they're switched on.
    private func menuBarParts(_ base: NSImage) -> [NSImage] {
        var parts = [base]
        if cpuTempInMenuBar, let celsius = temps.cpu?.celsius {
            parts.append(MenuBarThermometer.image(celsius: celsius, size: iconSize))
        }
        if showBatteryItem, let level = batteryStatus.level {
            // Battery size is its own setting; the main Icon Size doesn't affect it.
            parts.append(BatteryIcon.image(level, style: batteryStyle, showPercent: batteryShowsPercent,
                                           height: batteryIconSize))
        }
        return parts
    }

    /// One value + kind per panel fader, in panel order.
    private var liveChannels: [(value: Double, kind: ChannelKind)] {
        ChannelLevels.channels(audio: audio, displays: displays, keyboard: keyboard,
                               input: input, router: router, mics: mics)
    }
}
