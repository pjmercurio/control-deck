import SwiftUI

/// Quick Timer section body (header is drawn by the panel): three dials, each set by dragging
/// around it, with a small start/stop button below. Standard draws a flat ring; Brushed Metal
/// and Wood draw a mixer knob inside a ring of LEDs.
struct QuickTimerContent: View {
    @ObservedObject var timers: QuickTimers

    var body: some View {
        // The model only signals "a second passed"; passing the time in makes each running cell's
        // inputs change, so SwiftUI redraws its countdown instead of reusing the last frame.
        let now = Date()
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(timers.slots) { slot in
                    TimerCell(slot: slot, now: now, timers: timers)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// Collapsed header: the time left on each timer that's running or finished.
struct QuickTimerBadge: View {
    @ObservedObject var timers: QuickTimers
    @Environment(\.panelSkin) private var skin

    var body: some View {
        let active = timers.slots.filter { $0.state != .idle }
        HStack(spacing: 8) {
            ForEach(active) { slot in
                HStack(spacing: 3) {
                    Circle().fill(TimerStyle.color(slot.id, skin)).frame(width: 6, height: 6)
                    Text(slot.state == .done ? "Done" : TimerFormat.clock(slot.remaining()))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(slot.isRunning ? Color.primary : Color.secondary)
                }
            }
        }
    }
}

enum TimerStyle {
    static func color(_ index: Int, _ skin: PanelSkin) -> Color {
        let colors: [Color] = skin == .wood
            ? [Color(red: 1, green: 0.71, blue: 0.28), Color(red: 1, green: 0.54, blue: 0.36), Color(red: 0.96, green: 0.84, blue: 0.43)]
            : [Color(red: 0.22, green: 0.54, blue: 0.87), Color(red: 0.83, green: 0.33, blue: 0.49), Color(red: 0.11, green: 0.62, blue: 0.46)]
        return colors[index % colors.count]
    }
}

// MARK: - Cell

private struct TimerCell: View {
    let slot: QuickTimers.Slot
    let now: Date
    let timers: QuickTimers
    @Environment(\.panelSkin) private var skin

    private static let dialSize: CGFloat = 80

    var body: some View {
        let remaining = slot.remaining(at: now)
        let fraction = remaining / Double(QuickTimers.maxMinutes * 60)
        let color = TimerStyle.color(slot.id, skin)
        VStack(spacing: 5) {
            Group {
                if skin == .standard {
                    RingDial(fraction: fraction, color: color)
                } else {
                    LEDKnobDial(fraction: fraction, color: color, isRunning: slot.isRunning)
                }
            }
            .frame(width: Self.dialSize, height: Self.dialSize)
            .contentShape(Circle())
            .gesture(setGesture)
            .help(slot.isRunning ? "Stop the timer to change it" : "Drag around the dial to set 0–60 minutes")
            // Added after the drag gesture so clicks on the time reach the text field.
            .overlay {
                if skin == .standard {
                    timeLabel(remaining, color: color, size: 13)
                }
            }

            if skin != .standard {
                timeLabel(remaining, color: color, size: 11)
            }

            TimerButton(icon: buttonIcon, isOn: slot.isRunning, tint: color,
                        isEnabled: slot.minutes > 0 || slot.state != .idle) {
                timers.toggle(slot.id)
            }
            .help(buttonHelp)
        }
    }

    /// Editable minutes while idle; a plain countdown or "Done" otherwise.
    @ViewBuilder
    private func timeLabel(_ remaining: TimeInterval, color: Color, size: CGFloat) -> some View {
        let font = Font.system(size: size, weight: .semibold, design: .rounded).monospacedDigit()
        switch slot.state {
        case .idle:
            MinutesField(minutes: slot.minutes, font: font) { timers.setMinutes($0, for: slot.id) }
        case .running:
            Text(TimerFormat.clock(remaining)).font(font)
        case .done:
            Text("Done").font(font).foregroundStyle(color)
        }
    }

    private var buttonIcon: String {
        slot.state == .idle ? "play.fill" : "stop.fill"
    }

    private var buttonHelp: String {
        switch slot.state {
        case .idle:    return "Start"
        case .running: return "Stop"
        case .done:    return "Clear"
        }
    }

    /// Angle around the dial → whole minutes. Crossing the top doesn't wrap 60 ↔ 0.
    private var setGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !slot.isRunning else { return }
                let dx = value.location.x - Self.dialSize / 2
                let dy = value.location.y - Self.dialSize / 2
                var degrees = atan2(dx, -dy) * 180 / .pi
                if degrees < 0 { degrees += 360 }
                var minutes = Int((degrees / 6).rounded())
                if slot.minutes >= 50 && minutes < 10 { minutes = 60 }
                if slot.minutes <= 10 && minutes > 50 { minutes = 0 }
                timers.setMinutes(minutes, for: slot.id)
            }
    }
}

// MARK: - Minutes field

/// "25 min" that turns into a borderless number field when clicked. Typing a number and pressing
/// Return (or clicking away) sets the timer; anything that isn't 0–60 is clamped or ignored.
private struct MinutesField: View {
    let minutes: Int
    let font: Font
    let onCommit: (Int) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(font)
            .multilineTextAlignment(.center)
            .frame(width: 52)
            .focused($focused)
            .onAppear { text = display }
            .onChange(of: minutes) { _, _ in if !focused { text = display } }
            .onChange(of: focused) { _, isFocused in
                if isFocused { text = "\(minutes)" } else { commit() }
            }
            .onSubmit { focused = false }
            .help("Click to type the minutes")
    }

    private var display: String { "\(minutes) min" }

    private func commit() {
        let digits = text.filter(\.isNumber)
        if let value = Int(digits.prefix(3)) { onCommit(min(QuickTimers.maxMinutes, value)) }
        text = display
    }
}

// MARK: - Standard: ring

private struct RingDial: View {
    let fraction: Double
    let color: Color

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                for k in 0..<60 {
                    let major = k % 5 == 0
                    let a = Double(k) * 6 * .pi / 180
                    let r0: CGFloat = major ? 35 : 36.5, r1: CGFloat = 38.5
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + r0 * sin(a), y: c.y - r0 * cos(a)))
                    p.addLine(to: CGPoint(x: c.x + r1 * sin(a), y: c.y - r1 * cos(a)))
                    ctx.stroke(p, with: .color(.secondary.opacity(major ? 0.7 : 0.35)), lineWidth: major ? 1 : 0.5)
                }
            }
            Circle()
                .stroke(Color.secondary.opacity(0.2), lineWidth: 6)
                .padding(10)
            Circle()
                .trim(from: 0, to: min(fraction, 0.9999))
                .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(10)
            if fraction > 0 {
                Circle()
                    .fill(Color.primary)
                    .frame(width: 9, height: 9)
                    .offset(y: -30)
                    .rotationEffect(.degrees(fraction * 360))
            }
        }
    }
}

// MARK: - Metal / Wood: mixer knob with LED ring

private struct LEDKnobDial: View {
    let fraction: Double
    let color: Color
    let isRunning: Bool
    @Environment(\.panelSkin) private var skin

    private static let ledCount = 30   // one per 2 minutes

    private var knobFace: [Color] {
        skin == .wood ? [Color(red: 0.48, green: 0.30, blue: 0.17), Color(red: 0.16, green: 0.09, blue: 0.05)]
                      : [Color(white: 1), Color(white: 0.64)]
    }
    private var knobEdge: Color {
        skin == .wood ? Color(red: 0.10, green: 0.05, blue: 0.02) : Color(white: 0.45)
    }
    private var ledOff: Color {
        skin == .wood ? Color(red: 0.23, green: 0.14, blue: 0.09) : Color(white: 0.56)
    }
    private var pointer: Color {
        if isRunning { return color }
        return skin == .wood ? Color(red: 0.95, green: 0.9, blue: 0.78) : Color(white: 0.2)
    }

    var body: some View {
        let lit = Int((fraction * Double(Self.ledCount)).rounded())
        ZStack {
            // LEDs, starting just right of the top and running clockwise.
            ForEach(0..<Self.ledCount, id: \.self) { k in
                let on = k < lit
                Circle()
                    .fill(on ? color : ledOff)
                    .frame(width: on ? 4 : 3, height: on ? 4 : 3)
                    .shadow(color: on ? color.opacity(0.9) : .clear, radius: on ? 2 : 0)
                    .offset(y: -36)
                    .rotationEffect(.degrees(Double(k) * 12 + 6))
            }
            // Knob body with knurled rim.
            Circle()
                .fill(LinearGradient(colors: knobFace, startPoint: .top, endPoint: .bottom))
                .frame(width: 54, height: 54)
                .shadow(color: .black.opacity(0.45), radius: 1.5, y: 2)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                for k in 0..<48 {
                    let a = Double(k) * 7.5 * .pi / 180
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + 24 * sin(a), y: c.y - 24 * cos(a)))
                    p.addLine(to: CGPoint(x: c.x + 26.5 * sin(a), y: c.y - 26.5 * cos(a)))
                    ctx.stroke(p, with: .color(knobEdge.opacity(0.55)), lineWidth: 0.7)
                }
            }
            .frame(width: 54, height: 54)
            // Cap: a slightly recessed disc.
            Circle()
                .fill(LinearGradient(colors: knobFace.reversed(), startPoint: .top, endPoint: .bottom))
                .frame(width: 44, height: 44)
            Circle()
                .fill(LinearGradient(colors: knobFace, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 40, height: 40)
            Capsule()
                .fill(pointer)
                .frame(width: 2.6, height: 9)
                .shadow(color: isRunning ? color.opacity(0.8) : .clear, radius: 1.5)
                .offset(y: -13)
                .rotationEffect(.degrees(fraction * 360))
        }
    }
}

// MARK: - Button

/// Small start/pause button: a tinted circle in Standard, a tiny backlit key on Metal and Wood.
private struct TimerButton: View {
    let icon: String
    let isOn: Bool
    let tint: Color
    let isEnabled: Bool
    let action: () -> Void
    @Environment(\.panelSkin) private var skin

    var body: some View {
        Button(action: action) {
            if skin == .standard {
                Image(systemName: icon)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(isOn ? tint : Color.secondary.opacity(0.18)))
            } else {
                Image(systemName: icon)
                    .font(.system(size: 7, weight: .black))
                    .foregroundStyle(isOn ? Color(red: 1, green: 0.78, blue: 0.3)
                                          : (skin == .wood ? Color(red: 0.3, green: 0.2, blue: 0.1) : Color(white: 0.25)))
                    .shadow(color: isOn ? Color.orange.opacity(0.9) : .white.opacity(0.7), radius: isOn ? 2 : 0, y: isOn ? 0 : 1)
                    .frame(width: 26, height: 14)
                    .background {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(LinearGradient(colors: keyFace, startPoint: .top, endPoint: .bottom))
                            .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.4), lineWidth: 0.6))
                            .shadow(color: .black.opacity(0.4), radius: 0.8, y: 1)
                    }
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
    }

    private var keyFace: [Color] {
        if isOn { return [Color(white: 0.25), Color(white: 0.12)] }
        return skin == .wood ? [Color(red: 0.97, green: 0.93, blue: 0.82), Color(red: 0.82, green: 0.74, blue: 0.58)]
                             : [Color(white: 0.97), Color(white: 0.78)]
    }
}
