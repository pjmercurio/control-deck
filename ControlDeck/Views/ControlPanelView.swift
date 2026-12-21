import SwiftUI
import ServiceManagement
import CoreAudio

struct ControlPanelView: View {
    @EnvironmentObject private var audio: AudioController
    @EnvironmentObject private var displays: DisplayController
    @EnvironmentObject private var keyboard: KeyboardBacklightController
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage("panelLayout") private var layout: PanelLayout = .vertical
    @AppStorage("panelTheme") private var theme: PanelTheme = .standard
    @Environment(\.colorScheme) private var systemScheme
    private var skeuo: Bool { theme != .standard }
    /// The metal theme always uses console faders; otherwise the user's layout/style.
    private var effectiveLayout: PanelLayout { skeuo && layout == .vertical ? .faders : layout }
    private var effectiveFaderStyle: FaderStyle { skeuo ? .console : faderStyle }
    @AppStorage("menuBarIcon") private var icon: MenuBarIcon = .faders
    @AppStorage("faderStyle") private var faderStyle: FaderStyle = .console
    @AppStorage("showBatteryItem") private var showBatteryItem = true
    @AppStorage("batteryShowsPercent") private var batteryShowsPercent = true
    @AppStorage("batteryIconStyle") private var batteryStyle: BatteryIconStyle = .glass
    @StateObject private var bluetooth = BluetoothController()
    @EnvironmentObject private var input: InputController
    /// Fast-ticking monitors. Held via a non-publishing container so their updates redraw only the
    /// views that observe them (meters, charts, gauges) — not the whole panel.
    @StateObject private var live = PanelLiveModels()
    private var battery: BatteryMonitor { live.battery }
    private var cpu: CPUMonitor { live.cpu }
    private var memory: MemoryMonitor { live.memory }
    private var micMeter: InputLevelMeter { live.micMeter }
    private var deviceMeter: DeviceLevelMeter { live.deviceMeter }
    private var temps: TempMonitor { TempMonitor.shared }
    @AppStorage("liveMicLevel") private var liveMicLevel = true
    @AppStorage("volumeChangeSound") private var volumeChangeSound = true
    @AppStorage("colorfulFaders") private var colorfulFaders = true

    /// Same palette as the app icon (cyan, pink, amber), then green, purple, orange.
    static let faderPalette: [Color] = [
        Color(red: 0.25, green: 0.86, blue: 1.0),
        Color(red: 1.0, green: 0.36, blue: 0.67),
        Color(red: 1.0, green: 0.73, blue: 0.25),
        Color(red: 0.35, green: 0.88, blue: 0.45),
        Color(red: 0.66, green: 0.5, blue: 1.0),
        Color(red: 1.0, green: 0.5, blue: 0.25),
    ]

    /// Fill colour for the fader in column `i` (nil = the style's default colour).
    private func channelTint(_ i: Int) -> Color? {
        colorfulFaders ? Self.faderPalette[i % Self.faderPalette.count] : nil
    }
    @State private var showInputPicker = false
    @State private var showOutputPicker = false
    @AppStorage("bluetoothShowDisconnected") private var showDisconnected = false
    @AppStorage("collapsedSections") private var collapsedRaw = ""
    @State private var contentHeight: CGFloat = 480

    private func isCollapsed(_ id: String) -> Bool { CollapsedSections.contains(collapsedRaw, id) }

    @AppStorage(DetachableSection.key) private var detachedRaw = ""
    private func isDetached(_ section: DetachableSection) -> Bool { DetachableSection.contains(detachedRaw, section) }

    static let panelWidth: CGFloat = 320
    /// Width of the section column inside the panel's 14 pt margins.
    static let contentWidth: CGFloat = panelWidth - 28

    /// Tallest the scrolling part may get: the screen's usable height minus room for the footer.
    private var maxScrollHeight: CGFloat {
        ((NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.height ?? 900) - 70
    }
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var mics: MicRouter

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                sections
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                    })
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .frame(height: min(contentHeight, maxScrollHeight))

            GrooveDivider()
            footer
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .frame(width: Self.panelWidth)
        .background { PanelBackground() }
        .environment(\.panelSkin, theme.skin)
        // Textured themes fix the scheme for contrast: light on aluminium, dark on walnut.
        .environment(\.colorScheme, theme.skin.colorScheme ?? systemScheme)
        .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
        // Menu items don't stay alive, so react to the setting (and layout) here.
        .onChange(of: input.currentID) { _, _ in micMeter.inputDidChange() }
        .onChange(of: liveMicLevel) { _, on in
            micMeter.isActive = on && layout != .horizontal
            updateDeviceMeters()
        }
        .onChange(of: routedInputs.map(\.id)) { _, ids in
            input.refreshOtherVolumes(ids)
            updateDeviceMeters()
        }
        .onChange(of: routedOutputs.map(\.id)) { _, ids in audio.refreshOtherVolumes(ids) }
        .onChange(of: layout) { _, newLayout in micMeter.isActive = liveMicLevel && newLayout != .horizontal }
        // The panel stays alive between openings; re-sync whenever it's shown.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            displays.refresh()
            keyboard.refresh()
            battery.refresh()
            bluetooth.refresh()
            input.refresh()
            input.refreshOtherVolumes(routedInputs.map(\.id))
            audio.refreshOtherVolumes(routedOutputs.map(\.id))
            if let window = note.object as? NSWindow, PanelCoordinator.isMenuBarPanel(window) {
                cpu.isVisible = true
                memory.isVisible = true
                temps.isVisible = true
                micMeter.isActive = liveMicLevel && layout != .horizontal
                updateDeviceMeters()
            }
        }
        // Stop publishing CPU samples (and scanning processes) once the panel is dismissed.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if let window = note.object as? NSWindow, PanelCoordinator.isMenuBarPanel(window) {
                cpu.isVisible = false
                memory.isVisible = false
                temps.isVisible = false
                micMeter.isActive = false
                deviceMeter.setActive([])
            }
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 11) {
            if layout != .horizontal {
                verticalSliders
                GrooveDivider()
                routingSection
                GrooveDivider()
                quickNoteSection
                if !isDetached(.quickRecord) {
                    GrooveDivider()
                    quickRecordSection
                }
                GrooveDivider()
                quickTimerSection
                if !isDetached(.sports) {
                    GrooveDivider()
                    sportsSection
                }
                GrooveDivider()
                bluetoothSection
                GrooveDivider()
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Display", settingsURL: "x-apple.systempreferences:com.apple.Displays-Settings.extension",
                                  collapseID: "display", icon: .symbol("display"),
                                  collapsedAccessory: AnyView(miniAppearanceToggles))
                    if !isCollapsed("display") { appearanceToggles }
                }
                GrooveDivider()
                cpuSection
                GrooveDivider()
                memorySection
                if temps.isAvailable && !isDetached(.temps) {
                    GrooveDivider()
                    tempsSection
                }
                if !isDetached(.drumSet) {
                    GrooveDivider()
                    drumSetSection
                }
                if !isDetached(.piano) {
                    GrooveDivider()
                    pianoSection
                }
            } else {
                soundSection
                GrooveDivider()
                quickNoteSection
                if !isDetached(.quickRecord) {
                    GrooveDivider()
                    quickRecordSection
                }
                GrooveDivider()
                quickTimerSection
                if !isDetached(.sports) {
                    GrooveDivider()
                    sportsSection
                }
                GrooveDivider()
                bluetoothSection
                GrooveDivider()
                displaySection
                if keyboard.isAvailable {
                    GrooveDivider()
                    keyboardSection
                }
                GrooveDivider()
                cpuSection
                GrooveDivider()
                memorySection
                if temps.isAvailable && !isDetached(.temps) {
                    GrooveDivider()
                    tempsSection
                }
                if !isDetached(.drumSet) {
                    GrooveDivider()
                    drumSetSection
                }
                if !isDetached(.piano) {
                    GrooveDivider()
                    pianoSection
                }
            }
            if !isDetached(.battery) {
                BatterySectionHost(monitor: battery, inMenuBar: $showBatteryItem)
            }
        }
        // A fixed width, so the scroll view doesn't re-centre the column whenever a section
        // grows wider or narrower as it expands (which nudged every header sideways).
        .frame(width: Self.contentWidth, alignment: .leading)
        .padding(14)
    }

    // MARK: Sound

    private var soundSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Sound", settingsURL: "x-apple.systempreferences:com.apple.Sound-Settings.extension",
                          collapseID: "sound", icon: .symbol("speaker.wave.2.fill"),
                          collapsedAccessory: AnyView(currentOutputBadge))
            if !isCollapsed("sound") {
            HStack(spacing: 8) {
                Button {
                    audio.setMuted(!audio.muted)
                } label: {
                    Image(systemName: audio.muted ? "speaker.slash.fill" : "speaker.fill")
                        .frame(width: 18)
                }
                .buttonStyle(.plain)
                .disabled(!audio.muteSettable)
                .help(audio.muted ? "Unmute" : "Mute")

                Slider(value: Binding(get: { audio.muted ? 0 : audio.volume },
                                      set: { audio.setVolume($0) }))
                    .disabled(!audio.volumeSettable)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
            if !audio.volumeSettable {
                Caption("This output doesn't support software volume")
            }

            Text("Output").font(.caption).foregroundStyle(.secondary).padding(.top, 2)
            deviceList
            }
            Divider().padding(.vertical, 4)
            routingSection
        }
    }

    // MARK: Bluetooth

    private var bluetoothSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CollapseTitle(title: "Bluetooth", id: "bluetooth", icon: .bluetooth)
                Spacer()
                if bluetooth.canTogglePower {
                    Toggle("", isOn: Binding(get: { bluetooth.poweredOn }, set: { bluetooth.setPower($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .help(bluetooth.poweredOn ? "Turn Bluetooth off" : "Turn Bluetooth on")
                }
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Open Bluetooth settings")
            }
            .frame(height: SectionHeader.height)

            if isCollapsed("bluetooth") {
                EmptyView()
            } else if bluetooth.poweredOn {
                let connected = bluetooth.devices.filter(\.isConnected)
                let disconnected = bluetooth.devices.filter { !$0.isConnected }
                if connected.isEmpty {
                    Caption("No devices connected")
                }
                VStack(spacing: 2) {
                    ForEach(connected) { bluetoothRow($0) }
                }
                if showDisconnected && !disconnected.isEmpty {
                    Text("Disconnected").font(.caption).foregroundStyle(.secondary).padding(.top, 2)
                    // Cap at 5 rows; scroll the rest.
                    if disconnected.count > 5 {
                        ScrollView(.vertical) {
                            VStack(spacing: 2) { ForEach(disconnected) { bluetoothRow($0) } }
                        }
                        .frame(height: 5 * 34)
                    } else {
                        VStack(spacing: 2) { ForEach(disconnected) { bluetoothRow($0) } }
                    }
                }
                if !disconnected.isEmpty {
                    Toggle(showDisconnected ? "Show Disconnected" : "Show Disconnected (\(disconnected.count))",
                           isOn: $showDisconnected)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
            } else {
                Caption("Bluetooth is off")
            }
        }
    }

    // MARK: Collapsed-header summaries

    /// Icon of the selected output device, styled like the selected row in the device list.
    private var currentOutputBadge: some View {
        let device = audio.devices.first { $0.id == audio.currentID }
        return ZStack {
            Circle().fill(Color.accentColor)
            Image(systemName: device?.symbol ?? "speaker.wave.2")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
        }
        .frame(width: 23, height: 23)
        .help(device.map { "Output: \($0.name)" } ?? "No output")
    }

    private var miniAppearanceToggles: some View {
        MiniToggle(symbol: "circle.lefthalf.filled", isOn: displays.darkMode, tint: .primary,
                   help: "Dark Mode") { displays.setDarkMode(!displays.darkMode) }
    }

    // MARK: Temps

    private var tempsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Temps", collapseID: "temps", icon: .symbol("thermometer.medium"),
                          collapsedAccessory: AnyView(CPUTempBadge(temps: temps)))
                .detachable(.temps)
            if !isCollapsed("temps") {
                TempsSectionContent(temps: temps)
            }
        }
    }

    // MARK: CPU

    private var cpuSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "CPU & GPU", help: "Open Activity Monitor", collapseID: "cpu", icon: .symbol("cpu"),
                          collapsedAccessory: AnyView(CPUGaugeBadge(cpu: cpu))) {
                NSApp.keyWindow?.close()
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
            if !isCollapsed("cpu") {
                CPUSectionContent(cpu: cpu)
                    .onDisappear { cpu.wantsProcesses = false }
            }
        }
    }

    // MARK: Memory

    private var memorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Memory", help: "Open Activity Monitor", collapseID: "memory", icon: .symbol("memorychip"),
                          collapsedAccessory: AnyView(MemoryGaugeBadge(memory: memory))) {
                NSApp.keyWindow?.close()
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
            if !isCollapsed("memory") {
                MemorySectionContent(memory: memory)
                    .onDisappear { memory.wantsProcesses = false }
            }
        }
    }

    private func bluetoothRow(_ device: BTDevice) -> some View {
        BluetoothRow(device: device, busy: bluetooth.busy.contains(device.id)) {
            bluetooth.toggleConnection(device)
        }
    }

    /// Custom per-app routes ("app icon → output" / "app icon ← input"). The gear opens the routing window.
    // MARK: Quick Note

    private var quickNoteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Quick Note", collapseID: "quickNote", icon: .symbol("note.text"))
            if !isCollapsed("quickNote") { QuickNoteContent() }
        }
    }

    // MARK: Drum Set

    private var drumSetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Drum Set", collapseID: "drumSet", icon: .drum)
                .detachable(.drumSet)
            if !isCollapsed("drumSet") { DrumSetContent() }
        }
    }

    // MARK: Piano

    private var pianoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Piano", collapseID: "piano", icon: .symbol("pianokeys"))
                .detachable(.piano)
            if !isCollapsed("piano") { PianoContent() }
        }
    }

    // MARK: Sports

    private var sportsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Sports", help: "Choose leagues", collapseID: "sports",
                          icon: .symbol("sportscourt"),
                          collapsedAccessory: AnyView(SportsBadge(scores: SportsScores.shared)),
                          menu: AnyView(SportsLeagueMenu()))
                .detachable(.sports)
            if !isCollapsed("sports") { SportsContent(scores: SportsScores.shared) }
        }
    }

    // MARK: Quick Timer

    private var quickTimerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Quick Timer", collapseID: "quickTimer", icon: .symbol("timer"),
                          collapsedAccessory: AnyView(QuickTimerBadge(timers: QuickTimers.shared)))
            if !isCollapsed("quickTimer") { QuickTimerContent(timers: QuickTimers.shared) }
        }
    }

    private var quickRecordSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Quick Record", collapseID: "quickRecord", icon: .symbol("mic"),
                          collapsedAccessory: AnyView(QuickRecordBadge(recorder: QuickRecorder.shared)))
                .detachable(.quickRecord)
            if !isCollapsed("quickRecord") {
                QuickRecordContent(recorder: QuickRecorder.shared,
                                   faderStyle: effectiveLayout == .faders ? effectiveFaderStyle : nil,
                                   tint: channelTint(1) ?? (effectiveLayout == .faders ? .accentColor : .primary))
            }
        }
    }

    private var routingSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Advanced Audio Routing", help: "Open the audio routing window", collapseID: "routing",
                          icon: .symbol("arrow.triangle.branch")) {
                NSApp.keyWindow?.close()   // the MenuBarExtra panel is key while it's open
                RoutingWindowController.shared.show(router: router, audio: audio, mics: mics)
            }
            if !isCollapsed("routing") {
            if router.rules.isEmpty && mics.feeds.filter(\.enabled).isEmpty && mics.inputUses.isEmpty {
                Caption("No custom routes. Every app uses the system input and output.")
            }
            if !router.rules.isEmpty {
                Text("Custom Outputs").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                ForEach(router.rules.values.sorted { $0.appName < $1.appName }, id: \.bundleID) { rule in
                    RouteRow(rule: rule,
                             icon: router.icon(for: rule.bundleID),
                             deviceName: audio.devices.first { $0.uid == rule.outputUID }?.name ?? "Disconnected device",
                             error: router.errors[rule.bundleID],
                             onVolume: { router.setVolume($0, for: rule.bundleID) },
                             onRemove: { router.removeRule(rule.bundleID) })
                }
            }
            if !mics.feeds.filter(\.enabled).isEmpty || !mics.inputUses.isEmpty {
                Text("Custom Inputs").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                ForEach(mics.feeds.filter(\.enabled)) { feed in
                    HStack(spacing: 6) {
                        Image(systemName: "mic.fill").frame(width: 18).foregroundStyle(.secondary)
                        Text(mics.name(of: feed.sourceUID)).font(.caption).lineLimit(1)
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                        Text(mics.name(of: feed.virtualUID)).font(.caption).lineLimit(1)
                        if mics.errors[feed.id] != nil {
                            Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.yellow)
                                .help(mics.errors[feed.id] ?? "")
                        }
                        Spacer()
                        LevelMeter(meter: mics.meter, feedID: feed.id).frame(width: 36, height: 4)
                    }
                    .padding(.horizontal, 6)
                }
                ForEach(mics.inputUses) { use in
                    HStack(spacing: 6) {
                        Image(nsImage: router.icon(for: use.bundleID)).resizable().frame(width: 18, height: 18)
                        Image(systemName: "arrow.left").font(.caption2).foregroundStyle(.secondary)
                        Text(use.deviceName).font(.caption).lineLimit(1)
                        Spacer()
                    }
                    .help(use.appName)
                    .padding(.horizontal, 6)
                }
            }
            }
        }
    }

    @ViewBuilder
    private func level(value: Binding<Double>, symbol: @escaping (Double) -> String,
                       tint: Color? = nil, onSymbolTap: (() -> Void)? = nil) -> some View {
        if effectiveLayout == .faders {
            Fader(value: value, symbol: symbol(value.wrappedValue), style: effectiveFaderStyle,
                  tint: tint ?? .accentColor, width: columnWidth + 2, onSymbolTap: onSymbolTap)
        } else {
            VerticalSlider(value: value, symbol: symbol, tint: tint ?? .primary,
                           width: columnWidth, onSymbolTap: onSymbolTap)
        }
    }

    // MARK: Routed outputs

    /// Output devices that custom routes send audio to, other than the main output (which has Volume).
    private var routedOutputs: [AudioOutputDevice] { ChannelLevels.routedOutputs(audio: audio, router: router) }

    /// Fader for a routed output: the device's own volume when it has one; otherwise (e.g. HDMI)
    /// the route volume of every app routed there, moved together.
    @ViewBuilder
    private func routedOutputColumn(_ device: AudioOutputDevice, index: Int) -> some View {
        let rules = router.rules.values.filter { $0.outputUID == device.uid }
        let hasVolume = audio.otherSettable.contains(device.id)
        let routeVolume = rules.map(\.volume).max() ?? 1
        SliderColumn(label: device.name) {
            level(value: Binding(get: {
                                     hasVolume ? (audio.otherVolumes[device.id] ?? 0) : routeVolume
                                 }, set: { v in
                                     if hasVolume { audio.setVolume(v, for: device.id) }
                                     else { rules.forEach { router.setVolume(v, for: $0.bundleID) } }
                                 }),
                  symbol: { v in
                      v < 0.01 ? "speaker.slash.fill"
                          : v < 0.34 ? "speaker.wave.1.fill"
                          : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
                  },
                  tint: channelTint(index))
        } accessory: { EmptyView() }
        .help("\(device.name): " + rules.map(\.appName).sorted().joined(separator: ", "))
    }

    // MARK: Routed inputs

    /// Live meters for routed inputs follow the Mic meter: panel open, Live Mic Level on, vertical layout.
    private func updateDeviceMeters() {
        let on = micMeter.isActive && liveMicLevel && layout != .horizontal
        deviceMeter.setActive(on ? Set(routedInputs.map(\.uid)) : [])
    }

    /// Real (non-virtual) inputs used by an enabled mic feed or by an app recording from a
    /// non-default input — excluding the current system input, which already has the Mic fader.
    private var routedInputs: [AudioOutputDevice] { ChannelLevels.routedInputs(input: input, mics: mics) }

    /// Bars/faders shrink a little when extra columns would overflow the 320pt panel.
    private var columnWidth: CGFloat {
        let count = 2 + routedOutputs.count + routedInputs.count + displays.displays.filter { $0.isBuiltIn || $0.controllable }.count
            + (keyboard.isAvailable ? 1 : 0)
        let available: CGFloat = 320 - 28
        return min(50, (available - 8 * CGFloat(count - 1)) / CGFloat(count))
    }

    /// Fader for a routed input: the device's own input volume when it has one,
    /// otherwise the gain of the mic feed that uses it (0…200% mapped onto the fader).
    @ViewBuilder
    private func routedInputColumn(_ device: AudioOutputDevice, index: Int) -> some View {
        let feed = mics.feeds.first { $0.enabled && $0.sourceUID == device.uid }
        let hasVolume = input.otherSettable.contains(device.id)
        SliderColumn(label: device.name) {
            DeviceLevelControl(meter: deviceMeter, uid: device.uid, layout: effectiveLayout,
                               faderStyle: effectiveFaderStyle, width: columnWidth, tint: channelTint(index),
                               value: Binding(get: {
                                   hasVolume ? (input.otherVolumes[device.id] ?? 0) : (feed?.gain ?? 1) / 2
                               }, set: { v in
                                   if hasVolume { input.setVolume(v, for: device.id) }
                                   else if let feed { mics.setGain(v * 2, for: feed) }
                               }),
                               showsLive: liveMicLevel)
                .disabled(!hasVolume && feed == nil)
        } accessory: { EmptyView() }
        .help(hasVolume ? "\(device.name) input volume" : feed != nil ? "\(device.name) feed gain" : "\(device.name) has no adjustable volume")
    }

    private var deviceList: some View {
        VStack(spacing: 2) {
            ForEach(audio.devices) { device in
                DeviceRow(device: device, selected: device.id == audio.currentID) {
                    audio.select(device)
                }
            }
        }
    }

    // MARK: Vertical layout

    private var verticalSliders: some View {
        HStack(alignment: .top, spacing: 8) {
            SliderColumn(label: "Volume") {
                level(value: Binding(get: { audio.muted ? 0 : audio.volume },
                                              set: { audio.setVolume($0) }),
                               symbol: { v in
                                   v < 0.01 ? "speaker.slash.fill"
                                       : v < 0.34 ? "speaker.wave.1.fill"
                                       : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
                               },
                               tint: channelTint(0))
                    .disabled(!audio.volumeSettable)
            } accessory: {
                ChipButton(title: "Set…", help: audio.devices.first { $0.id == audio.currentID }
                                            .map { "Output: \($0.name)" } ?? "Choose output") {
                    showOutputPicker = true
                }
                .popover(isPresented: $showOutputPicker, arrowEdge: .bottom) {
                    OutputPickerPopover(audio: audio) { showOutputPicker = false }
                }
            }

            ForEach(Array(routedOutputs.enumerated()), id: \.element.id) { i, device in
                routedOutputColumn(device, index: 1 + i)
            }

            SliderColumn(label: "Mic") {
                MicLevelControl(meter: micMeter, layout: effectiveLayout, faderStyle: effectiveFaderStyle, width: columnWidth,
                                tint: channelTint(1 + routedOutputs.count),
                                value: Binding(get: { input.volume }, set: { input.setVolume($0) }),
                                showsLive: liveMicLevel)
                    .disabled(!input.volumeSettable)
            } accessory: {
                ChipButton(title: "Set…", help: input.current.map { "Input: \($0.name)" } ?? "Choose input") {
                    showInputPicker = true
                }
                .popover(isPresented: $showInputPicker, arrowEdge: .bottom) {
                    InputPickerPopover(input: input) { showInputPicker = false }
                }
            }

            ForEach(Array(routedInputs.enumerated()), id: \.element.id) { i, device in
                routedInputColumn(device, index: 2 + routedOutputs.count + i)
            }

            // Externals that don't answer DDC get no slider at all.
            let shownDisplays = displays.displays.filter { $0.isBuiltIn || $0.controllable }
            let displayBase = 2 + routedOutputs.count + routedInputs.count
            ForEach(Array(shownDisplays.enumerated()), id: \.element.id) { i, display in
                SliderColumn(label: display.isBuiltIn ? "Built-in" : display.name) {
                    level(value: Binding(get: { display.brightness },
                                                  set: { displays.setBrightness(display.id, $0) }),
                                   symbol: { $0 < 0.5 ? "sun.min.fill" : "sun.max.fill" },
                                   tint: channelTint(displayBase + i))
                        .disabled(!display.controllable)
                } accessory: {
                    if let auto = display.autoBrightness {
                        AutoChip(isOn: auto) { displays.setAutoBrightness(display.id, !auto) }
                    } else if display.note != nil {
                        DisplayWarningButton(display: display) { displays.rescanDDC() }
                    }
                }
            }

            if keyboard.isAvailable {
                SliderColumn(label: "Keyboard") {
                    level(value: Binding(get: { keyboard.brightness },
                                                  set: { keyboard.setBrightness($0) }),
                                   symbol: { $0 < 0.5 ? "light.min" : "light.max" },
                                   tint: channelTint(displayBase + shownDisplays.count))
                } accessory: {
                    if let auto = keyboard.autoBrightness {
                        AutoChip(isOn: auto) { keyboard.setAutoBrightness(!auto) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Displays

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Displays", settingsURL: "x-apple.systempreferences:com.apple.Displays-Settings.extension",
                          collapseID: "displays", icon: .symbol("display"),
                          collapsedAccessory: AnyView(miniAppearanceToggles))
            if !isCollapsed("displays") {
            ForEach(displays.displays.filter { $0.isBuiltIn || $0.controllable }) { display in
                VStack(alignment: .leading, spacing: 4) {
                    Text(display.name).font(.subheadline.weight(.medium))
                    SliderRow(minSymbol: "sun.min", maxSymbol: "sun.max.fill",
                              value: Binding(get: { display.brightness },
                                             set: { displays.setBrightness(display.id, $0) }))
                        .disabled(!display.controllable)
                    HStack {
                        if let auto = display.autoBrightness {
                            AutoChip(isOn: auto) { displays.setAutoBrightness(display.id, !auto) }
                        }
                        if display.note != nil {
                            DisplayWarningButton(display: display) { displays.rescanDDC() }
                            if let note = display.note { Caption(note) }
                        }
                    }
                }
            }
            appearanceToggles
            }
        }
    }

    private var appearanceToggles: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ToggleTile(title: "Dark Mode", symbol: "circle.lefthalf.filled",
                           isOn: displays.darkMode, tint: .primary) {
                    displays.setDarkMode(!displays.darkMode)
                }
                ToggleTile(title: "Night Shift", symbol: "sun.horizon.fill",
                           isOn: displays.nightShiftOn, tint: .orange) {
                    displays.setNightShift(!displays.nightShiftOn)
                }
                .disabled(!displays.nightShiftAvailable)
                ToggleTile(title: "True Tone", symbol: "sun.max.trianglebadge.exclamationmark",
                           isOn: displays.trueToneOn, tint: .accentColor) {
                    displays.setTrueTone(!displays.trueToneOn)
                }
                .disabled(!displays.trueToneAvailable)
            }
            .padding(.top, 2)

            if displays.nightShiftOn {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Night Shift warmth").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("Less").font(.caption2).foregroundStyle(.secondary)
                        Slider(value: Binding(get: { displays.nightShiftStrength },
                                              set: { displays.setNightShiftStrength($0) }))
                            .tint(.orange)
                        Text("More").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Keyboard

    private var keyboardSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Keyboard Brightness", settingsURL: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
                          collapseID: "keyboard", icon: .symbol("keyboard"))
            if !isCollapsed("keyboard") {
                SliderRow(minSymbol: "light.min", maxSymbol: "light.max",
                          value: Binding(get: { keyboard.brightness }, set: { keyboard.setBrightness($0) }))
                if let auto = keyboard.autoBrightness {
                    AutoChip(isOn: auto) { keyboard.setAutoBrightness(!auto) }
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            PanelSettingsMenu()

            Toggle("Open at Login", isOn: $launchAtLogin)
                .toggleStyle(.checkbox)
                .font(.caption)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        NSLog("ControlDeck: login item change failed: \(error)")
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// The paintbrush menu in the footer. Its own view with its own settings, so the panel's frequent
/// redraws (meters, gauges, layout passes) don't rebuild the open menu, which made it close under
/// the pointer.
private struct PanelSettingsMenu: View {
    @AppStorage("panelLayout") private var layout: PanelLayout = .vertical
    @AppStorage("panelTheme") private var theme: PanelTheme = .standard
    @AppStorage("menuBarIcon") private var icon: MenuBarIcon = .faders
    @AppStorage("faderStyle") private var faderStyle: FaderStyle = .console
    @AppStorage("liveMicLevel") private var liveMicLevel = true
    @AppStorage("volumeChangeSound") private var volumeChangeSound = true
    @AppStorage("colorfulFaders") private var colorfulFaders = true

    var body: some View {
    Menu {
        Picker("Theme", selection: $theme) {
            ForEach(PanelTheme.allCases) { Text($0.title).tag($0) }
        }
        // Vertical Bars is the bars layout; each other choice is the faders layout in that style.
        Picker("Fader Style", selection: Binding<FaderStyle?>(
            get: { layout == .faders ? faderStyle : nil },
            set: { choice in
                if let choice {
                    faderStyle = choice
                    layout = .faders
                } else {
                    layout = .vertical
                }
            })) {
            Text("Vertical Bars").tag(FaderStyle?.none)
            ForEach(FaderStyle.allCases) { Text($0.title).tag(FaderStyle?.some($0)) }
        }
        Toggle("Colorful Faders", isOn: $colorfulFaders)
        Toggle("Volume Change Sound", isOn: $volumeChangeSound)
            .help("Plays a pop when the volume changes, only while macOS's own volume feedback is off.")
        Toggle("Live Mic Level", isOn: $liveMicLevel)
            .help("Shows the input level on the Mic fader while the panel is open (macOS shows the mic-in-use dot).")
        Divider()
        Picker("Menu Bar Icon", selection: $icon) {
            ForEach(MenuBarIcon.allCases) { option in
                Label { Text(option.title) } icon: { Image(nsImage: option.image) }.tag(option)
            }
        }
    } label: {
        Image(systemName: "paintbrush")
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .help("Layout & icon")
    }
}

// MARK: - Components

/// Icon + wrapping text with the icon in a fixed-width column, so every line of text aligns.
private struct CheckRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .center)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption)
    }
}

/// Small capsule toggle used under sliders.
private struct AutoChip: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        ChipButton(title: "Auto", isOn: isOn,
                   help: isOn ? "Automatic brightness is on" : "Automatic brightness is off",
                   action: action)
    }
}

/// Small capsule button ("Auto", "Set…", "Menu Bar").
struct ChipButton: View {
    let title: String
    var isOn = false
    var help = ""
    let action: () -> Void
    @Environment(\.skeuomorphic) private var skeuomorphic

    var body: some View {
        Button(action: action) {
            if skeuomorphic {
                PlasticKey(title: title, isOn: isOn)
            } else {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(isOn ? Color.accentColor : Color.secondary.opacity(0.18)))
                    .foregroundStyle(isOn ? Color.white : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// ⚠︎ button that explains why an external display can't be controlled.
private struct DisplayWarningButton: View {
    let display: DisplayInfo
    let onRetry: () -> Void
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Can't control \(display.name)").font(.headline)
                Text(display.note ?? "Brightness control is unavailable.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if !display.isBuiltIn {
                    Divider()
                    Text("Things to check").font(.subheadline.weight(.semibold))
                    VStack(alignment: .leading, spacing: 6) {
                        CheckRow(symbol: "slider.horizontal.below.rectangle",
                                 text: "DDC/CI is turned on in the monitor's on-screen menu.")
                        CheckRow(symbol: "cable.connector",
                                 text: "Connected by USB-C or DisplayPort. The built-in HDMI port on some Apple Silicon Macs doesn't pass DDC.")
                        CheckRow(symbol: "rectangle.connected.to.line.below",
                                 text: "No dock, hub or adapter in between. Many block DDC.")
                        CheckRow(symbol: "display.2",
                                 text: "Only one external monitor connected (monitors are matched by order).")
                    }
                }
                HStack {
                    Spacer()
                    Button("Retry") {
                        showing = false
                        onRetry()
                    }
                }
            }
            .padding(14)
            .frame(width: 300)
        }
        .help("Why can't this display be controlled?")
    }
}

private struct RouteRow: View {
    let rule: RouteRule
    let icon: NSImage
    let deviceName: String
    let error: String?
    let onVolume: (Double) -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
            Text(deviceName).font(.caption).lineLimit(1)
            if let error {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2).foregroundStyle(.yellow).help(error)
            }
            Spacer(minLength: 4)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Send \(rule.appName) back to the system output")
        }
        .help(rule.appName)
        .padding(.horizontal, 6)
    }
}

enum PanelLayout: String, CaseIterable, Identifiable {
    case vertical, faders, horizontal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .vertical:   return "Vertical Bars"
        case .faders:     return "Vertical Faders"
        case .horizontal: return "Classic (Horizontal)"
        }
    }
}

/// Vertical slider with a label underneath and an optional small control (mute, warning).
private struct SliderColumn<S: View, A: View>: View {
    let label: String
    @ViewBuilder var slider: S
    @ViewBuilder var accessory: A

    var body: some View {
        VStack(spacing: 6) {
            slider
            Text(label)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
                .engraved()
            accessory
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .channelWell()
    }
}

private struct SectionHeader: View {
    let title: String
    let help: String
    var collapseID: String?
    var icon: SectionIcon?
    /// Shown left of the gear, only while the section is collapsed.
    var collapsedAccessory: AnyView?
    let action: (() -> Void)?
    /// Gear opens this menu instead of running an action.
    var menu: AnyView?
    @AppStorage("collapsedSections") private var collapsedRaw = ""

    /// No gear button.
    init(title: String, collapseID: String? = nil, icon: SectionIcon? = nil, collapsedAccessory: AnyView? = nil) {
        self.title = title
        self.help = ""
        self.collapseID = collapseID
        self.icon = icon
        self.collapsedAccessory = collapsedAccessory
        self.action = nil
    }

    init(title: String, help: String, collapseID: String? = nil, icon: SectionIcon? = nil,
         collapsedAccessory: AnyView? = nil, action: @escaping () -> Void) {
        self.title = title
        self.help = help
        self.collapseID = collapseID
        self.icon = icon
        self.collapsedAccessory = collapsedAccessory
        self.action = action
    }

    /// Gear opens a menu of the section's own settings.
    init(title: String, help: String, collapseID: String? = nil, icon: SectionIcon? = nil,
         collapsedAccessory: AnyView? = nil, menu: AnyView) {
        self.title = title
        self.help = help
        self.collapseID = collapseID
        self.icon = icon
        self.collapsedAccessory = collapsedAccessory
        self.action = nil
        self.menu = menu
    }

    /// Gear opens a System Settings pane.
    init(title: String, settingsURL: String, collapseID: String? = nil, icon: SectionIcon? = nil,
         collapsedAccessory: AnyView? = nil) {
        self.init(title: title, help: "Open \(title) settings", collapseID: collapseID, icon: icon,
                  collapsedAccessory: collapsedAccessory) {
            if let url = URL(string: settingsURL) { NSWorkspace.shared.open(url) }
        }
    }

    private var isCollapsed: Bool { collapseID.map { CollapsedSections.contains(collapsedRaw, $0) } ?? false }

    var body: some View {
        HStack {
            if let collapseID {
                CollapseTitle(title: title, id: collapseID, icon: icon)
            } else {
                HStack(spacing: 5) {
                    if let icon { SectionIconView(icon: icon).padding(.trailing, 1) }
                    Text(title).font(.headline).engraved()
                }
            }
            Spacer()
            // Hidden rather than removed while expanded, so nothing in the row shifts.
            if let collapsedAccessory {
                collapsedAccessory
                    .opacity(isCollapsed ? 1 : 0)
                    .allowsHitTesting(isCollapsed)
                    .accessibilityHidden(!isCollapsed)
                    .animation(.easeInOut(duration: 0.15), value: isCollapsed)
            }
            if let action {
                Button(action: action) {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(help)
            } else if let menu {
                Menu { menu } label: {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(help)
            }
        }
        // Every header is one fixed height. Taller badges (gauges, thermometer, Display's toggle)
        // overhang into the gap around it instead of making their row taller than the rest.
        .frame(height: Self.height)
    }

    static let height: CGFloat = 20
}

private struct SliderRow: View {
    let minSymbol: String
    let maxSymbol: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: minSymbol).foregroundStyle(.secondary).frame(width: 18)
            Slider(value: $value)
            Image(systemName: maxSymbol).foregroundStyle(.secondary).frame(width: 18)
        }
    }
}

private struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct BluetoothRow: View {
    let device: BTDevice
    let busy: Bool
    let action: () -> Void
    @State private var hovering = false

    private var batterySymbol: String {
        guard let level = device.batteryLevel else { return "battery.100percent" }
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(device.isConnected ? Color.accentColor : Color.secondary.opacity(0.2))
                    Image(systemName: device.symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(device.isConnected ? Color.white : Color.primary)
                }
                .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(device.name).lineLimit(1)
                    if let battery = device.battery {
                        HStack(spacing: 3) {
                            Image(systemName: batterySymbol)
                            Text(battery)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if busy {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.secondary.opacity(0.12) : .clear))
            .contentShape(Rectangle())
            .opacity(device.isConnected || hovering ? 1 : 0.7)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(device.isConnected ? "Disconnect \(device.name)" : "Connect \(device.name)")
    }
}

private struct DeviceRow: View {
    let device: AudioOutputDevice
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(selected ? Color.accentColor : Color.secondary.opacity(0.2))
                    Image(systemName: device.symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                }
                .frame(width: 24, height: 24)
                Text(device.name).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.secondary.opacity(0.12) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct ToggleTile: View {
    let title: String
    let symbol: String
    let isOn: Bool
    let tint: Color
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.skeuomorphic) private var skeuomorphic

    /// LED colour per button in the metal theme.
    private var ledColor: Color { tint == .orange ? .orange : (tint == .primary ? Color(red: 0.4, green: 0.7, blue: 1) : .green) }

    var body: some View {
        Button(action: action) {
            if skeuomorphic {
                // Wide key filling the column; the LED replaces the On/Off caption.
                HardwareKey(symbol: symbol, title: title, isOn: isOn, ledColor: ledColor)
                    .contentShape(Rectangle())
            } else {
                VStack(spacing: 6) {
                    ZStack {
                        Circle().fill(isOn ? tint : Color.secondary.opacity(0.2))
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(isOn ? (tint == .primary ? Color(nsColor: .windowBackgroundColor) : .white) : .primary)
                    }
                    .frame(width: 38, height: 38)
                    Text(title).font(.caption)
                    Text(isEnabled ? (isOn ? "On" : "Off") : "Unavailable")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

// MARK: - Collapsing

/// Collapsed section IDs, stored comma-separated in one AppStorage key so every view sees the same state.
enum CollapsedSections {
    static func contains(_ raw: String, _ id: String) -> Bool {
        raw.split(separator: ",").contains { $0 == id }
    }

    static func toggled(_ raw: String, _ id: String) -> String {
        var set = Set(raw.split(separator: ",").map(String.init))
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        return set.sorted().joined(separator: ",")
    }
}

/// Section title with a disclosure chevron; clicking it collapses/expands the section.
struct CollapseTitle: View {
    let title: String
    let id: String
    var icon: SectionIcon? = nil
    @AppStorage("collapsedSections") private var raw = ""

    private var collapsed: Bool { CollapsedSections.contains(raw, id) }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { raw = CollapsedSections.toggled(raw, id) }
        } label: {
            HStack(spacing: 5) {
                if let icon { SectionIconView(icon: icon).padding(.trailing, 1) }
                Text(title).font(.headline).engraved()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .frame(width: 10)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(collapsed ? "Show \(title)" : "Hide \(title)")
    }
}

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Section icons

enum SectionIcon {
    case symbol(String)
    case bluetooth      // SF Symbols has no Bluetooth logo, so it's drawn
    case drum           // nor a drum
}

/// Leading icon for section titles, in a fixed-width slot so titles line up.
struct SectionIconView: View {
    let icon: SectionIcon

    var body: some View {
        Group {
            switch icon {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: 12, weight: .semibold))
            case .bluetooth:
                BluetoothGlyph()
                    .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .frame(width: 8, height: 13)
            case .drum:
                DrumGlyph()
                    .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 14, height: 13)
            }
        }
        .foregroundStyle(.secondary)
        .frame(width: 18)
    }
}

/// A snare drum with two crossed sticks resting on it.
struct DrumGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        // Head, shell and rounded bottom.
        path.addEllipse(in: CGRect(origin: p(0.04, 0.36), size: CGSize(width: rect.width * 0.92, height: rect.height * 0.24)))
        path.move(to: p(0.04, 0.48))
        path.addLine(to: p(0.04, 0.84))
        path.addQuadCurve(to: p(0.96, 0.84), control: p(0.5, 1.08))
        path.addLine(to: p(0.96, 0.48))
        // Sticks crossing above the head.
        path.move(to: p(0.16, 0.02)); path.addLine(to: p(0.62, 0.44))
        path.move(to: p(0.84, 0.02)); path.addLine(to: p(0.38, 0.44))
        return path
    }
}

/// The Bluetooth rune: a vertical stem with the two arrow loops.
struct BluetoothGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: p(0, 0.27))
        path.addLine(to: p(1, 0.73))
        path.addLine(to: p(0.5, 1))
        path.addLine(to: p(0.5, 0))
        path.addLine(to: p(1, 0.27))
        path.addLine(to: p(0, 0.73))
        return path
    }
}

// MARK: - Collapsed-header widgets

/// 20pt round toggle, a miniature ToggleTile.
private struct MiniToggle: View {
    let symbol: String
    let isOn: Bool
    let tint: Color
    let help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.skeuomorphic) private var skeuomorphic

    var body: some View {
        Button(action: action) {
            if skeuomorphic {
                HStack(spacing: 3) {
                    LED(isOn: isOn, color: Color(red: 0.4, green: 0.7, blue: 1), size: 4)
                    ZStack {
                        MetalButtonFace(isOn: isOn, diameter: 22)
                        Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).engraved()
                    }
                }
            } else {
                ZStack {
                    Circle().fill(isOn ? tint : Color.secondary.opacity(0.2))
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isOn ? (tint == .primary ? Color(nsColor: .windowBackgroundColor) : Color.white) : Color.primary)
                }
                .frame(width: 23, height: 23)
            }
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .help("\(help): \(isOn ? "On" : "Off")")
    }
}

/// Two small monochrome needle gauges (CPU and GPU) for the collapsed CPU & GPU header.
private struct CPUGaugeBadge: View {
    @ObservedObject var cpu: CPUMonitor

    var body: some View {
        let cpuLoad = (cpu.current?.user ?? 0) + (cpu.current?.system ?? 0)
        let gpuLoad = cpu.currentGPU?.device
        HStack(spacing: 6) {
            labeledGauge("CPU", cpuLoad)
            if let gpuLoad { labeledGauge("GPU", gpuLoad) }
        }
    }

    private func labeledGauge(_ label: String, _ value: Double) -> some View {
        VStack(spacing: 0) {
            NeedleGauge(value: value)
                .frame(width: 30, height: 17)
            Text(label)
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .help("\(label) \(Int((value * 100).rounded()))%")
    }
}

/// Monochrome half-dial in the system style: faint track, solid arc up to the value,
/// small ticks, and a needle pivoting from the bottom centre.
struct NeedleGauge: View {
    let value: Double   // 0…1

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let radius = min(w / 2, h) - 1.5
            let pivot = CGPoint(x: w / 2, y: h - 1)
            let v = min(max(value, 0), 1)
            ZStack {
                GaugeArc(center: pivot, radius: radius, fraction: 1)
                    .stroke(Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                GaugeArc(center: pivot, radius: radius, fraction: v)
                    .stroke(Color.primary.opacity(0.75), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                ForEach(0..<5) { i in
                    let angle = Angle.degrees(180 + Double(i) * 45)
                    Path { p in
                        p.move(to: point(pivot, radius - 4, angle))
                        p.addLine(to: point(pivot, radius - 2.6, angle))
                    }
                    .stroke(Color.secondary.opacity(0.6), lineWidth: 0.7)
                }
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 1.4, height: radius - 1.5)
                    .position(x: pivot.x, y: pivot.y - (radius - 1.5) / 2)
                    .rotationEffect(.degrees(-90 + 180 * v), anchor: UnitPoint(x: pivot.x / w, y: pivot.y / h))
                Circle()
                    .fill(Color.primary)
                    .frame(width: 3.5, height: 3.5)
                    .position(pivot)
            }
        }
        .animation(.easeOut(duration: 0.15), value: value)
    }

    private func point(_ c: CGPoint, _ r: CGFloat, _ a: Angle) -> CGPoint {
        let rad = CGFloat(a.radians)
        return CGPoint(x: c.x + r * cos(rad), y: c.y + r * sin(rad))
    }
}

private struct GaugeArc: Shape {
    let center: CGPoint
    let radius: CGFloat
    var fraction: Double = 1   // portion of the half circle, from the left

    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard fraction > 0 else { return p }
        p.addArc(center: center, radius: radius, startAngle: .degrees(180),
                 endAngle: .degrees(180 + 180 * min(fraction, 1)), clockwise: false)
        return p
    }
}

// MARK: - Input picker

/// Popover from the Mic fader's icon: pick the system input, with the input volume note.
private struct InputPickerPopover: View {
    @ObservedObject var input: InputController
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Input").font(.headline)
                Spacer()
                Button {
                    dismiss()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Open Sound input settings")
            }
            VStack(spacing: 2) {
                ForEach(input.devices) { device in
                    InputRow(device: device, selected: device.id == input.currentID) {
                        input.select(device)
                        dismiss()
                    }
                }
            }
            if !input.volumeSettable, input.current != nil {
                Text("This input doesn't support software volume.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 260)
    }
}

private struct InputRow: View {
    let device: AudioOutputDevice
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    private var symbol: String {
        switch device.transport {
        case UInt32(kAudioDeviceTransportTypeBuiltIn): return "laptopcomputer"
        case UInt32(kAudioDeviceTransportTypeBluetooth), UInt32(kAudioDeviceTransportTypeBluetoothLE): return "headphones"
        case UInt32(kAudioDeviceTransportTypeVirtual), UInt32(kAudioDeviceTransportTypeAggregate): return "waveform"
        case UInt32(kAudioDeviceTransportTypeUSB): return "mic.fill"
        default: return "mic"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(selected ? Color.accentColor : Color.secondary.opacity(0.2))
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                }
                .frame(width: 24, height: 24)
                Text(device.name).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.secondary.opacity(0.12) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Mic control with live level

/// Observes the input meter directly so its 15 Hz updates redraw only this column.
private struct MicLevelControl: View {
    @ObservedObject var meter: InputLevelMeter
    let layout: PanelLayout
    let faderStyle: FaderStyle
    let width: CGFloat
    var tint: Color? = nil
    @Binding var value: Double
    let showsLive: Bool

    private var live: Double? { showsLive ? meter.level : nil }

    var body: some View {
        if layout == .faders {
            Fader(value: $value, symbol: value < 0.01 ? "mic.slash.fill" : "mic.fill", style: faderStyle,
                  tint: tint ?? .accentColor, width: width + 2, liveLevel: live)
        } else {
            VerticalSlider(value: $value, symbol: { $0 < 0.01 ? "mic.slash.fill" : "mic.fill" },
                           tint: tint ?? .primary, width: width, liveLevel: live)
        }
    }
}

// MARK: - Output picker

/// Popover from the Volume fader's "Set…" chip: pick the system output.
private struct OutputPickerPopover: View {
    @ObservedObject var audio: AudioController
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Output").font(.headline)
                Spacer()
                Button {
                    dismiss()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?output") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Open Sound output settings")
            }
            VStack(spacing: 2) {
                ForEach(audio.devices) { device in
                    DeviceRow(device: device, selected: device.id == audio.currentID) {
                        audio.select(device)
                        dismiss()
                    }
                }
            }
            if !audio.volumeSettable {
                Text("This output doesn't support software volume.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 260)
    }
}

/// Routed-input fader with its own live level (observes DeviceLevelMeter so only this column redraws).
private struct DeviceLevelControl: View {
    @ObservedObject var meter: DeviceLevelMeter
    let uid: String
    let layout: PanelLayout
    let faderStyle: FaderStyle
    let width: CGFloat
    var tint: Color? = nil
    @Binding var value: Double
    let showsLive: Bool

    private var live: Double? { showsLive ? (meter.levels[uid] ?? 0) : nil }

    var body: some View {
        if layout == .faders {
            Fader(value: $value, symbol: value < 0.01 ? "mic.slash.fill" : "mic.fill", style: faderStyle,
                  tint: tint ?? .accentColor, width: width + 2, liveLevel: live)
        } else {
            VerticalSlider(value: $value, symbol: { $0 < 0.01 ? "mic.slash.fill" : "mic.fill" },
                           tint: tint ?? .primary, width: width, liveLevel: live)
        }
    }
}

// MARK: - Live model container

/// Owns the panel's frequently-updating monitors. Has no @Published properties of its own, so
/// holding it as a @StateObject never invalidates the panel; child views observe the monitors directly.
final class PanelLiveModels: ObservableObject {
    let battery = BatteryMonitor()
    let cpu = CPUMonitor()
    let memory = MemoryMonitor()
    let micMeter = InputLevelMeter()
    let deviceMeter = DeviceLevelMeter()
}

/// Observes the battery monitor so its 5 s updates redraw only the Battery section.
private struct BatterySectionHost: View {
    @ObservedObject var monitor: BatteryMonitor
    let inMenuBar: Binding<Bool>

    var body: some View {
        if let info = monitor.info {
            GrooveDivider()
            BatterySection(info: info, collapseID: "battery", inMenuBar: inMenuBar, detachable: true)
        }
    }
}

// MARK: - Sections moved to the menu bar

/// The window of a section's own menu bar item: the section as it is in the panel (always
/// expanded), in the panel's theme, with a button to move it back into the panel.
struct DetachedSectionWindow: View {
    let section: DetachableSection
    @AppStorage("panelLayout") private var layout: PanelLayout = .vertical
    @AppStorage("panelTheme") private var theme: PanelTheme = .standard
    @AppStorage("faderStyle") private var faderStyle: FaderStyle = .console
    @AppStorage("colorfulFaders") private var colorfulFaders = true
    @Environment(\.colorScheme) private var systemScheme
    @StateObject private var battery = DetachedBattery()

    private var skeuo: Bool { theme != .standard }
    private var effectiveLayout: PanelLayout { skeuo && layout == .vertical ? .faders : layout }
    private var effectiveFaderStyle: FaderStyle { skeuo ? .console : faderStyle }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                content
            }
            .frame(width: ControlPanelView.contentWidth, alignment: .leading)
            .padding(14)

            GrooveDivider()
            HStack {
                Button {
                    section.setDetached(false)
                } label: {
                    Label("Move to Panel", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Put \(section.title) back in the main panel")
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: ControlPanelView.panelWidth)
        .background { PanelBackground() }
        .environment(\.panelSkin, theme.skin)
        .environment(\.colorScheme, theme.skin.colorScheme ?? systemScheme)
        .contextMenu {
            Button("Move to Panel") { section.setDetached(false) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .battery:
            if let info = battery.monitor.info {
                BatterySectionLive(monitor: battery.monitor, fallback: info)
            } else {
                SectionHeader(title: "Battery", icon: .symbol("battery.100percent"))
                Text("No battery found.").font(.caption).foregroundStyle(.secondary)
            }
        case .drumSet:
            SectionHeader(title: "Drum Set", icon: .drum)
            DrumSetContent()
        case .piano:
            SectionHeader(title: "Piano", icon: .symbol("pianokeys"))
            PianoContent()
        case .sports:
            SectionHeader(title: "Sports", help: "Choose leagues", icon: .symbol("sportscourt"),
                          menu: AnyView(SportsLeagueMenu()))
            SportsContent(scores: SportsScores.shared)
        case .quickRecord:
            SectionHeader(title: "Quick Record", icon: .symbol("mic"))
            QuickRecordContent(recorder: QuickRecorder.shared,
                               faderStyle: effectiveLayout == .faders ? effectiveFaderStyle : nil,
                               tint: colorfulFaders ? ControlPanelView.faderPalette[1]
                                    : (effectiveLayout == .faders ? .accentColor : .primary))
        case .temps:
            SectionHeader(title: "Temps", icon: .symbol("thermometer.medium"))
            TempsSectionContent(temps: TempMonitor.shared)
                .onAppear { TempMonitor.shared.isVisible = true }
        }
    }
}

/// Holds a battery monitor for the detached Battery window (the panel's own lives in the panel).
private final class DetachedBattery: ObservableObject {
    let monitor = BatteryMonitor()
}

/// Observes the monitor so the detached Battery section updates as the battery does.
private struct BatterySectionLive: View {
    @ObservedObject var monitor: BatteryMonitor
    let fallback: BatteryInfo

    var body: some View {
        BatterySection(info: monitor.info ?? fallback)
    }
}
