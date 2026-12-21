import SwiftUI
import Combine

@main
struct ControlDeckApp: App {
    @StateObject private var audio = AudioController()
    @StateObject private var displays = DisplayController()
    @StateObject private var keyboard = KeyboardBacklightController()
    @StateObject private var router = AudioRouter()
    @StateObject private var mics = MicRouter()
    @StateObject private var input = InputController()
    @AppStorage(DetachableSection.key) private var detachedRaw = ""

    init() {
        MenuBarIcon.migrateStoredChoice()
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
                .environmentObject(TempMonitor.shared)
        } label: {
            MenuBarLabel(audio: audio, displays: displays, keyboard: keyboard,
                         router: router, mics: mics, input: input)
        }
        .menuBarExtraStyle(.window)

        // Sections moved out of the panel, each its own item. Removing one from the menu bar
        // (⌘-drag) puts it back in the panel too.
        detachedItem(.battery)
        detachedItem(.temps)
        detachedItem(.sports)
        detachedItem(.quickRecord)
        detachedItem(.drumSet)
        detachedItem(.piano)
    }

    private func detachedItem(_ section: DetachableSection) -> some Scene {
        MenuBarExtra(isInserted: Binding(
            get: { DetachableSection.contains(detachedRaw, section) },
            set: { inserted in
                guard inserted != DetachableSection.contains(detachedRaw, section) else { return }
                detachedRaw = DetachableSection.updated(detachedRaw, section, detached: inserted)
            }
        )) {
            DetachedSectionWindow(section: section)
        } label: {
            DetachedSectionLabel(section: section)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar item's image. Its own view, observing what only the menu bar shows (timer
/// countdowns, temperature, battery), so those updates redraw just the label. When the app scene
/// observed them, every timer tick rebuilt the whole panel too, closing any menu open in it.
private struct MenuBarLabel: View {
    @ObservedObject var audio: AudioController
    @ObservedObject var displays: DisplayController
    @ObservedObject var keyboard: KeyboardBacklightController
    @ObservedObject var router: AudioRouter
    @ObservedObject var mics: MicRouter
    @ObservedObject var input: InputController
    @ObservedObject private var temps = TempMonitor.shared
    @ObservedObject private var quickTimers = QuickTimers.shared
    @ObservedObject private var recorder = QuickRecorder.shared
    @ObservedObject private var pulse = RecordingPulse.shared
    @ObservedObject private var sports = SportsScores.shared
    @StateObject private var batteryStatus = BatteryStatusMonitor()
    @AppStorage("cpuTempInMenuBar") private var cpuTempInMenuBar = false
    @AppStorage("menuBarIcon") private var icon: MenuBarIcon = .faders
    private let iconSize = MenuBarIcon.size
    // Faders follows the panel's look, so a change there redraws the icon.
    @AppStorage("panelLayout") private var panelLayout: PanelLayout = .vertical
    @AppStorage("faderStyle") private var faderStyle: FaderStyle = .console
    @AppStorage("showBatteryItem") private var showBatteryItem = true
    @AppStorage("batteryShowsPercent") private var batteryShowsPercent = true
    @AppStorage("batteryIconStyle") private var batteryStyle: BatteryIconStyle = .glass
    @AppStorage("batteryIconSize") private var batteryIconSize: Double = 18
    @AppStorage(QuickNote.textKey) private var quickNote = ""
    @AppStorage(QuickNote.inMenuBarKey) private var quickNoteInMenuBar = false
    @AppStorage(QuickNote.sizeKey) private var quickNoteSize = QuickNote.defaultSize
    @AppStorage("panelTheme") private var panelTheme: PanelTheme = .standard
    @AppStorage(DetachableSection.key) private var detachedRaw = ""

    /// Moved to its own menu bar item, so this label leaves out what that item shows.
    private func detached(_ section: DetachableSection) -> Bool { DetachableSection.contains(detachedRaw, section) }

    var body: some View {
        let base = icon.image(levels: icon.showsLiveLevels ? liveChannels.map(\.value) : nil,
                              kinds: liveChannels.map(\.kind), size: iconSize)
        let parts = menuBarParts(base)
        Image(nsImage: MenuBarComposer.compose(parts, spacing: 6 * iconSize / 18,
                                               height: parts.map(\.size.height).max() ?? CGFloat(iconSize)))
    }

    /// Quick Note text, active timers, main icon, then the CPU thermometer and the battery when they're switched on.
    private func menuBarParts(_ base: NSImage) -> [NSImage] {
        var parts: [NSImage] = []
        if quickNoteInMenuBar, let text = QuickNote.menuBarText(quickNote) {
            parts.append(MenuBarNote.image(text, fontSize: quickNoteSize))
        }
        if recorder.isRecording && !detached(.quickRecord) {
            parts.append(Self.recordingDot(glow: pulse.glow))
        }
        if let timers = MenuBarTimers.image(timerEntries, fontSize: QuickTimers.menuBarSize) {
            parts.append(timers)
        }
        if !detached(.sports), let scores = MenuBarScores.image(sports.menuBarGames, logos: sports.logos, fontSize: 9) {
            parts.append(scores)
        }
        parts.append(base)
        if cpuTempInMenuBar && !detached(.temps), let celsius = temps.cpu?.celsius {
            parts.append(MenuBarThermometer.image(celsius: celsius, size: iconSize))
        }
        if showBatteryItem && !detached(.battery), let level = batteryStatus.level {
            // Battery size is its own setting; the main Icon Size doesn't affect it.
            parts.append(BatteryIcon.image(level, style: batteryStyle, showPercent: batteryShowsPercent,
                                           height: batteryIconSize))
        }
        return parts
    }

    /// Red record symbol shown while Quick Record is recording, with a red glow of strength
    /// `glow` (0…1) around it.
    static func recordingDot(glow: Double) -> NSImage {
        // Drawn rather than an SF Symbol, whose image isn't quite square, so the dot is a true
        // circle; the canvas leaves room for the glow.
        let side: CGFloat = 20, ring: CGFloat = 11, dot: CGFloat = 7.5
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            func circle(_ d: CGFloat) -> NSBezierPath {
                NSBezierPath(ovalIn: NSRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d))
            }
            // Glow: a red halo fading out from the ring to the canvas edge, its strength pulsing.
            let reach = ring / 2 + (side / 2 - ring / 2) * (0.55 + 0.45 * glow)
            let a = 0.25 + 0.5 * glow
            let red = { (alpha: Double) in NSColor.systemRed.withAlphaComponent(alpha) }
            NSGradient(colorsAndLocations: (red(a), 0), (red(a), ring / 2 / reach),
                       (red(a * 0.45), (ring / 2 / reach + 1) / 2), (red(a * 0.12), 0.85), (red(0), 1))?
                .draw(fromCenter: c, radius: 0, toCenter: c, radius: reach, options: [])
            // Ring and dot.
            NSColor.white.setFill()
            circle(ring).fill()
            NSColor.systemRed.setFill()
            circle(dot).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Recording"
        return image
    }

    /// Running and finished timers, coloured as their dials are in the current theme.
    private var timerEntries: [MenuBarTimers.Entry] {
        let now = Date()
        return quickTimers.slots.compactMap { slot in
            let text: String
            switch slot.state {
            case .idle:    return nil
            case .running: text = TimerFormat.clock(slot.remaining(at: now))
            case .done:    text = "Done"
            }
            return MenuBarTimers.Entry(color: NSColor(TimerStyle.color(slot.id, panelTheme.skin)), text: text)
        }
    }

    /// One value + kind per panel fader, in panel order.
    private var liveChannels: [(value: Double, kind: ChannelKind)] {
        ChannelLevels.channels(audio: audio, displays: displays, keyboard: keyboard,
                               input: input, router: router, mics: mics)
    }
}

/// Drives the menu bar record icon's pulsing glow while Quick Record is recording. Kept apart
/// from the recorder so the ~15 updates a second redraw only the menu bar label.
final class RecordingPulse: ObservableObject {
    static let shared = RecordingPulse()
    /// 0…1, easing in and out over a 1.6 s cycle.
    @Published private(set) var glow: Double = 0
    private var timer: Timer?
    private var started = Date()
    private var observer: AnyCancellable?

    private init() {
        observer = QuickRecorder.shared.$state
            .map { if case .recording = $0 { return true } else { return false } }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] recording in recording ? self?.start() : self?.stop() }
    }

    private func start() {
        guard timer == nil else { return }
        started = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            let t = Date().timeIntervalSince(self.started)
            self.glow = 0.5 - 0.5 * cos(t * 2 * .pi / 1.6)
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        glow = 0
    }
}

// MARK: - Labels of sections moved to the menu bar

/// What a detached section's own item shows: the battery, the CPU thermometer, pinned scores,
/// the recording dot while recording, or the section's icon.
private struct DetachedSectionLabel: View {
    let section: DetachableSection

    var body: some View {
        switch section {
        case .battery: BatteryItemLabel()
        case .temps: TempsItemLabel()
        case .sports: SportsItemLabel()
        case .quickRecord: RecordItemLabel()
        case .drumSet: Image(nsImage: Self.drum)
        case .piano: Image(systemName: "pianokeys")
        }
    }

    /// The Drum Set section's drum, as a template image so it takes the menu bar's colour.
    static let drum: NSImage = {
        let image = NSImage(size: NSSize(width: 17, height: 16), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(DrumGlyph().path(in: rect.insetBy(dx: 1, dy: 1)).cgPath)
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Drum Set"
        return image
    }()
}

private struct BatteryItemLabel: View {
    @StateObject private var status = BatteryStatusMonitor()
    @AppStorage("batteryShowsPercent") private var showsPercent = true
    @AppStorage("batteryIconStyle") private var style: BatteryIconStyle = .glass
    @AppStorage("batteryIconSize") private var size: Double = 18

    var body: some View {
        if let level = status.level {
            Image(nsImage: BatteryIcon.image(level, style: style, showPercent: showsPercent, height: size))
        } else {
            Image(systemName: "battery.100percent")
        }
    }
}

private struct TempsItemLabel: View {
    @ObservedObject private var temps = TempMonitor.shared
    private let iconSize = MenuBarIcon.size

    var body: some View {
        if let celsius = temps.cpu?.celsius {
            Image(nsImage: MenuBarThermometer.image(celsius: celsius, size: iconSize))
        } else {
            Image(systemName: "thermometer.medium")
        }
    }
}

private struct SportsItemLabel: View {
    @ObservedObject private var sports = SportsScores.shared

    var body: some View {
        if let image = MenuBarScores.image(sports.menuBarGames, logos: sports.logos, fontSize: 9) {
            Image(nsImage: image)
        } else {
            Image(systemName: "sportscourt")
        }
    }
}

private struct RecordItemLabel: View {
    @ObservedObject private var recorder = QuickRecorder.shared
    @ObservedObject private var pulse = RecordingPulse.shared

    var body: some View {
        if recorder.isRecording {
            Image(nsImage: MenuBarLabel.recordingDot(glow: pulse.glow))
        } else {
            Image(systemName: "mic")
        }
    }
}
