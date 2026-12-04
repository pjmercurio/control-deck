import SwiftUI

/// Hosts the routing UI in a regular window. Managed by hand (not a SwiftUI `Window` scene)
/// so it never auto-opens at launch and can be brought forward from an LSUIElement app.
final class RoutingWindowController {
    static let shared = RoutingWindowController()
    private var window: NSWindow?

    func show(router: AudioRouter, audio: AudioController, mics: MicRouter, tab: RoutingView.Tab = .output) {
        router.refresh()
        mics.refresh()
        UserDefaults.standard.set(tab.rawValue, forKey: "routingTab")
        if window == nil {
            let view = RoutingView()
                .environmentObject(router)
                .environmentObject(audio)
                .environmentObject(mics)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "Audio Routing"
            w.contentView = NSHostingView(rootView: view)
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("ControlDeckRouting")
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct RoutingView: View {
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var audio: AudioController
    @EnvironmentObject private var mics: MicRouter
    @AppStorage("routingTab") private var tab: Tab = .output
    @State private var showIdleApps = false

    enum Tab: String, CaseIterable, Identifiable {
        case output = "App Outputs", input = "App Inputs"
        var id: String { rawValue }
    }

    private var visibleApps: [AudioApp] {
        router.apps.filter { showIdleApps || $0.hasAudioProcess || router.rules[$0.bundleID] != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 260)
            .padding(.vertical, 12)

            Divider()

            switch tab {
            case .output: outputTab
            case .input: inputTab
            }
        }
        .frame(minWidth: 480, minHeight: 420)
    }

    // MARK: Outputs

    private var outputTab: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    ForEach(visibleApps) { app in
                        AppOutputRow(app: app,
                                     devices: audio.devices,
                                     selection: router.outputUID(for: app.bundleID),
                                     volume: router.volume(for: app.bundleID),
                                     error: router.errors[app.bundleID],
                                     onSelect: { router.setOutput($0, for: app) },
                                     onVolume: { router.setVolume($0, for: app.bundleID) })
                    }
                } header: {
                    Text("Apps send audio to the system output unless routed here. Routes apply whenever the app plays and are remembered across launches.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            Divider()
            HStack {
                Toggle("Show apps that haven't opened audio", isOn: $showIdleApps)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Button("Reset All Routes") { router.removeAll() }
                    .disabled(router.rules.isEmpty)
            }
            .padding(10)
        }
    }

    // MARK: Inputs

    private var inputTab: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    ForEach(mics.feeds) { feed in
                        MicFeedRow(feed: feed)
                    }
                    if mics.virtualDevices.isEmpty {
                        Label("No virtual loopback device found. Install BlackHole (or similar) to create one.",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("A mic feed plays any input into a virtual device like BlackHole. Pick that virtual device as the microphone in an app (Zoom, Discord, OBS…) and it hears the input you chose here. Use one virtual device per feed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }

                Section("Apps using a non-default input") {
                    if mics.inputUses.isEmpty {
                        Text("None right now. Apps appear here while they record from something other than the system input.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(mics.inputUses) { use in
                        HStack(spacing: 10) {
                            Image(nsImage: router.icon(for: use.bundleID)).resizable().frame(width: 22, height: 22)
                            Text(use.appName)
                            Spacer()
                            Image(systemName: "arrow.left").foregroundStyle(.secondary)
                            Text(use.deviceName).foregroundStyle(.secondary)
                            if let feed = mics.feeds.first(where: { $0.virtualUID == use.deviceUID && $0.enabled }) {
                                Text("(\(mics.name(of: feed.sourceUID)))").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            Divider()
            HStack {
                Text("System input: \(mics.defaultInputUID.map { mics.name(of: $0) } ?? "None")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    mics.addFeed()
                } label: {
                    Label("Add Mic Feed", systemImage: "plus")
                }
                .disabled(!mics.canAddFeed)
            }
            .padding(10)
        }
    }
}

private struct MicFeedRow: View {
    @EnvironmentObject private var mics: MicRouter
    let feed: MicFeed

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(get: { feed.enabled },
                                         set: { var f = feed; f.enabled = $0; mics.update(f) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()

                devicePicker(selection: feed.sourceUID, devices: mics.sources.filter { $0.uid != feed.virtualUID }) {
                    var f = feed; f.sourceUID = $0; mics.update(f)
                }
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                devicePicker(selection: feed.virtualUID, devices: mics.virtualDevices) {
                    var f = feed; f.virtualUID = $0; mics.update(f)
                }

                Button(role: .destructive) {
                    mics.remove(feed)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
            HStack(spacing: 8) {
                LevelMeter(meter: mics.meter, feedID: feed.id)
                    .frame(height: 5)
                if let error = mics.errors[feed.id] {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .lineLimit(1)
                }
                Spacer()
                if mics.defaultInputUID == feed.virtualUID {
                    Text("System input").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Use as System Input") { mics.makeSystemInput(feed.virtualUID) }
                        .font(.caption)
                        .buttonStyle(.link)
                }
            }
            .padding(.leading, 44)
        }
        .padding(.vertical, 4)
    }

    private func devicePicker(selection: String, devices: [AudioDeviceInfo],
                              onChange: @escaping (String) -> Void) -> some View {
        Picker("", selection: Binding(get: { selection }, set: onChange)) {
            ForEach(devices) { Label($0.name, systemImage: $0.symbol).tag($0.uid) }
            if !devices.contains(where: { $0.uid == selection }) {
                Text("Disconnected device").tag(selection)
            }
        }
        .labelsHidden()
        .frame(minWidth: 150)
    }
}

/// Simple horizontal peak meter fed by FeedMeter (10 Hz).
struct LevelMeter: View {
    @ObservedObject var meter: FeedMeter
    let feedID: UUID

    var body: some View {
        GeometryReader { geo in
            let level = CGFloat(min(1, meter.levels[feedID] ?? 0))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule()
                    .fill(level > 0.9 ? Color.red : (level > 0.6 ? Color.yellow : Color.green))
                    .frame(width: geo.size.width * level)
            }
        }
        .frame(maxWidth: 140)
        .animation(.linear(duration: 0.1), value: meter.levels[feedID] ?? 0)
    }
}

private struct AppOutputRow: View {
    let app: AudioApp
    let devices: [AudioOutputDevice]
    let selection: String?
    let volume: Double
    let error: String?
    let onSelect: (String?) -> Void
    let onVolume: (Double) -> Void

    private var isSystemSounds: Bool { app.bundleID == AudioRouter.systemSoundsID }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: app.icon).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                HStack(spacing: 4) {
                    if isSystemSounds {
                        Text("Alerts and interface sounds")
                    } else if app.isPlaying {
                        Image(systemName: "waveform").foregroundStyle(.green)
                        Text("Playing")
                    } else if app.hasAudioProcess {
                        Text("Idle")
                    } else {
                        Text("Not running audio")
                    }
                    if let error {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        Text(error).lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: Binding(get: { selection ?? "" },
                                          set: { onSelect($0.isEmpty ? nil : $0) })) {
                Text("System Output").tag("")
                Divider()
                ForEach(devices) { device in
                    Label(device.name, systemImage: device.symbol).tag(device.uid)
                }
                if let selection, !devices.contains(where: { $0.uid == selection }) {
                    Text("Disconnected device").tag(selection)
                }
            }
            .labelsHidden()
            .frame(width: 200)
        }
        .padding(.vertical, 3)
    }
}

/// Compact speaker + slider + percentage used for per-route volume / feed gain.
struct RouteVolumeControl: View {
    let volume: Double
    var maxValue: Double = 1
    let onChange: (Double) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: volume < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Slider(value: Binding(get: { volume }, set: onChange), in: 0...maxValue)
                .controlSize(.mini)
                .frame(width: 90)
            Text("\(Int((volume * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
    }
}
