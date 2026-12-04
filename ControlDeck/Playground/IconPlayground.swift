#if DEBUG
import SwiftUI

/// Design playground — open this file and use the Xcode canvas (⌥⌘↩).
/// Each variant is shown at real menu-bar size on light and dark bars, plus enlarged.
struct IconPlayground: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Menu bar icon variants").font(.title3.bold())
            ForEach(MenuBarIcon.allCases) { icon in
                HStack(spacing: 16) {
                    Text(icon.title).frame(width: 150, alignment: .leading)
                    FakeMenuBar(icon: icon, dark: false)
                    FakeMenuBar(icon: icon, dark: true)
                    Image(nsImage: icon.image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 54, height: 54)
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(24)
    }
}

/// A strip that mimics the right side of the menu bar so the icon can be judged in context.
private struct FakeMenuBar: View {
    let icon: MenuBarIcon
    let dark: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: icon.image)
            Image(systemName: "speaker.slash.fill")
            Image(systemName: "wifi")
            Text("Wed 12/2 3:03").font(.system(size: 13))
        }
        .foregroundStyle(dark ? Color.white : Color.black)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(dark ? Color(white: 0.16) : Color(white: 0.93))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// Vertical slider sizes/tints side by side.
private struct SliderPlayground: View {
    @State private var a = 0.35
    @State private var b = 0.7
    @State private var c = 0.55
    @State private var d = 0.9

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VerticalSlider(value: $a, symbol: { $0 < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill" })
            VerticalSlider(value: $b, symbol: { _ in "sun.max.fill" })
            VerticalSlider(value: $c, symbol: { _ in "sun.max.fill" }, tint: .orange)
            VerticalSlider(value: $d, symbol: { _ in "light.max" }, height: 100, width: 40)
        }
        .padding(24)
    }
}

/// All fader styles side by side, three channels each.
private struct FaderPlayground: View {
    @State private var levels: [Double] = [0.3, 0.75, 0.55]

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            ForEach(FaderStyle.allCases) { style in
                VStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Fader(value: $levels[0], symbol: "speaker.wave.2.fill", style: style)
                        Fader(value: $levels[1], symbol: "sun.max.fill", style: style)
                        Fader(value: $levels[2], symbol: "light.max", style: style, tint: .orange)
                    }
                    Text(style.title).font(.caption)
                }
            }
        }
        .padding(24)
    }
}

/// Every battery style across states, on dark and light menu bars, plus one enlarged.
private struct BatteryIconPlayground: View {
    private let states: [(String, BatteryLevel)] = [
        ("100%", BatteryLevel(percent: 100, charging: false, pluggedIn: false, lowPower: false)),
        ("62%", BatteryLevel(percent: 62, charging: false, pluggedIn: false, lowPower: false)),
        ("Charging", BatteryLevel(percent: 41, charging: true, pluggedIn: true, lowPower: false)),
        ("Held 80%", BatteryLevel(percent: 80, charging: false, pluggedIn: true, lowPower: false)),
        ("17%", BatteryLevel(percent: 17, charging: false, pluggedIn: false, lowPower: false)),
        ("6%", BatteryLevel(percent: 6, charging: false, pluggedIn: false, lowPower: false)),
        ("Low Power", BatteryLevel(percent: 48, charging: false, pluggedIn: false, lowPower: true)),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ForEach(BatteryIconStyle.allCases) { style in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(style.title).font(.headline)
                        ForEach([true, false], id: \.self) { dark in
                            HStack(spacing: 12) {
                                ForEach(states, id: \.0) { state in
                                    VStack(spacing: 3) {
                                        Image(nsImage: BatteryIcon.image(state.1, style: style, showPercent: true))
                                            .foregroundStyle(dark ? Color.white : Color.black)
                                        Text(state.0).font(.system(size: 8)).foregroundStyle(dark ? Color.white.opacity(0.6) : Color.black.opacity(0.6))
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(dark ? Color(white: 0.16) : Color(white: 0.93))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        HStack(spacing: 16) {
                            Image(nsImage: BatteryIcon.image(states[1].1, style: style, showPercent: true, height: 54))
                            Image(nsImage: BatteryIcon.image(states[2].1, style: style, showPercent: false, height: 54))
                        }
                    }
                }
            }
            .padding(24)
        }
        .frame(minWidth: 640, minHeight: 700)
    }
}

#Preview("Battery icon") { BatteryIconPlayground() }
#Preview("Faders") { FaderPlayground() }
#Preview("Icons") { IconPlayground() }
#Preview("Sliders") { SliderPlayground() }
#Preview("Panel (live hardware)") {
    ControlPanelView()
        .environmentObject(AudioController())
        .environmentObject(DisplayController())
        .environmentObject(KeyboardBacklightController())
        .environmentObject(AudioRouter())
        .environmentObject(MicRouter())
        .environmentObject(InputController())
        .environmentObject(TempMonitor())
}
#endif
