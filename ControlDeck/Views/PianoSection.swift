import SwiftUI
import AppKit

/// Piano section body: one octave, played by clicking or from the keyboard, laid out like
/// Logic's Musical Typing: white keys on the middle row (A S D F G H J K), black keys on the row
/// above (W E, T Y U). Z and X move down or up an octave. Holding Shift is the sustain pedal.
struct PianoContent: View {
    /// Octave and held keys live in a model object: the keyboard monitor's closure keeps a copy
    /// of this view from when it was installed, and only a shared object stays current in it.
    @StateObject private var state = PianoState()
    private var octave: Int { state.octave }
    private var pressed: Set<Int> { state.pressed }
    @State private var keyMonitor: Any?
    @Environment(\.panelSkin) private var skin

    private static let whiteKeys: [(semitone: Int, key: Character)] = [
        (0, "a"), (2, "s"), (4, "d"), (5, "f"), (7, "g"), (9, "h"), (11, "j"), (12, "k"),
    ]
    /// Black keys and the white key they sit after (by index in `whiteKeys`).
    private static let blackKeys: [(semitone: Int, key: Character, after: Int)] = [
        (1, "w", 0), (3, "e", 1), (6, "t", 3), (8, "y", 4), (10, "u", 5),
    ]
    private static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B", "C"]

    private static let height: CGFloat = 104
    private static let range = 1...6

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                octaveButton("minus", "Z", enabled: octave > Self.range.lowerBound) { shiftOctave(-1) }
                Text("C\(octave) – C\(octave + 1)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 64)
                octaveButton("plus", "X", enabled: octave < Self.range.upperBound) { shiftOctave(1) }
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) { pedalLabel }
            keyboard
        }
        .frame(maxWidth: .infinity)
        // A key let go in another window isn't reported here, so lift everything when leaving.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            releaseAll()
        }
        .onAppear(perform: startKeys)
        .onDisappear(perform: stopKeys)
    }

    // MARK: Keyboard

    private var keyboard: some View {
        GeometryReader { geo in
            let whiteWidth = geo.size.width / CGFloat(Self.whiteKeys.count)
            let blackWidth = whiteWidth * 0.6
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Self.whiteKeys, id: \.semitone) { entry in
                        PianoKey(isBlack: false, isDown: pressed.contains(entry.semitone),
                                 label: String(entry.key).uppercased(), skin: skin,
                                 onDown: { down(entry.semitone, clicked: true) },
                                 onUp: { up(entry.semitone) })
                            .frame(width: whiteWidth)
                            .help(noteName(entry.semitone))
                    }
                }
                ForEach(Self.blackKeys, id: \.semitone) { entry in
                    PianoKey(isBlack: true, isDown: pressed.contains(entry.semitone),
                             label: String(entry.key).uppercased(), skin: skin,
                             onDown: { down(entry.semitone, clicked: true) },
                             onUp: { up(entry.semitone) })
                        .frame(width: blackWidth, height: Self.height * 0.6)
                        .offset(x: whiteWidth * CGFloat(entry.after + 1) - blackWidth / 2)
                        .help(noteName(entry.semitone))
                }
            }
        }
        .frame(height: Self.height)
    }

    private func octaveButton(_ symbol: String, _ key: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 18, height: 16)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help("Octave \(symbol == "minus" ? "down" : "up") (\(key))")
    }

    /// Shows that Shift sustains, lit while the pedal is down.
    private var pedalLabel: some View {
        Text("⇧ Sustain")
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(state.sustain ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(RoundedRectangle(cornerRadius: 4)
                .fill(state.sustain ? Color.accentColor : Color.primary.opacity(0.08)))
            .help("Hold Shift to sustain notes")
    }

    private func noteName(_ semitone: Int) -> String {
        Self.names[semitone] + String(octave + (semitone == 12 ? 1 : 0))
    }

    private func midi(_ semitone: Int) -> UInt8 { UInt8(12 * (state.octave + 1) + semitone) }

    // MARK: Playing

    private func down(_ semitone: Int, clicked: Bool = false) {
        if clicked { InstrumentKeys.used(.piano) }
        guard !state.pressed.contains(semitone) else { return }
        state.pressed.insert(semitone)
        PianoSynth.shared.noteOn(midi(semitone))
    }

    private func up(_ semitone: Int) {
        guard state.pressed.remove(semitone) != nil else { return }
        PianoSynth.shared.noteOff(midi(semitone))
    }

    private func setSustain(_ on: Bool) {
        guard state.sustain != on else { return }
        state.sustain = on
        PianoSynth.shared.sustain = on
    }

    private func releaseAll() {
        for semitone in state.pressed { up(semitone) }
        setSustain(false)
    }

    private func shiftOctave(_ by: Int) {
        // Let go of held notes first, so none is left sounding in the old octave.
        for semitone in state.pressed { up(semitone) }
        state.octave = min(Self.range.upperBound, max(Self.range.lowerBound, state.octave + by))
        preload()
    }

    /// Readies the shown octave's notes in the background, so no key waits on its first press.
    private func preload() {
        PianoSynth.shared.preload(midi(0)...midi(12))
    }

    private static func semitone(for key: Character) -> Int? {
        whiteKeys.first { $0.key == key }?.semitone ?? blackKeys.first { $0.key == key }?.semitone
    }

    /// Plays from the keyboard while the panel is in front, except while typing in a text field.
    private func startKeys() {
        InstrumentKeys.appeared(.piano)
        preload()
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
            if event.type == .flagsChanged {
                // Lifting Shift always lifts the pedal; pressing it only counts while playing here.
                setSustain(event.modifierFlags.contains(.shift) && InstrumentKeys.owns(.piano)
                           && !(event.window?.firstResponder is NSText))
                return event
            }
            guard InstrumentKeys.owns(.piano),
                  event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                  !(event.window?.firstResponder is NSText),
                  let key = event.charactersIgnoringModifiers?.lowercased().first else { return event }
            if key == "z" || key == "x" {
                if event.type == .keyDown, !event.isARepeat { shiftOctave(key == "z" ? -1 : 1) }
                return nil
            }
            guard let semitone = Self.semitone(for: key) else { return event }
            if event.type == .keyDown {
                if !event.isARepeat { down(semitone) }
            } else {
                up(semitone)
            }
            return nil
        }
    }

    private func stopKeys() {
        InstrumentKeys.disappeared(.piano)
        releaseAll()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

private final class PianoState: ObservableObject {
    @Published var octave: Int = UserDefaults.standard.object(forKey: "pianoOctave") as? Int ?? 4 {   // C4 = middle C
        didSet { UserDefaults.standard.set(octave, forKey: "pianoOctave") }
    }
    /// Held keys, as semitones from the octave's C (0…12).
    @Published var pressed: Set<Int> = []
    /// Sustain pedal (Shift) down.
    @Published var sustain = false
}

/// One key: ivory or ebony, rounded at the front, with its letter near the bottom. A held key
/// sinks slightly and takes the accent colour.
private struct PianoKey: View {
    let isBlack: Bool
    let isDown: Bool
    let label: String
    let skin: PanelSkin
    let onDown: () -> Void
    let onUp: () -> Void
    @State private var mouseDown = false

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: isBlack ? 3 : 5, bottomTrailingRadius: isBlack ? 3 : 5)
        ZStack(alignment: .bottom) {
            shape.fill(fill)
            shape.strokeBorder(Color.black.opacity(isBlack ? 0.6 : 0.25), lineWidth: 0.75)
            if isDown {
                shape.fill(Color.accentColor.opacity(isBlack ? 0.55 : 0.35))
            }
            Text(label)
                .font(.system(size: isBlack ? 8.5 : 10, weight: .semibold, design: .rounded))
                .foregroundStyle(isBlack ? Color.white.opacity(0.75) : Color.black.opacity(0.45))
                .padding(.bottom, isBlack ? 5 : 7)
        }
        .padding(.horizontal, isBlack ? 0 : 0.5)
        .offset(y: isDown ? 1 : 0)
        .shadow(color: .black.opacity(isBlack ? 0.45 : 0.18), radius: isDown ? 0.5 : 1.5, y: isDown ? 0.5 : 1.5)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !mouseDown else { return }
                mouseDown = true
                onDown()
            }
            .onEnded { _ in
                mouseDown = false
                onUp()
            })
        .animation(.easeOut(duration: 0.06), value: isDown)
    }

    private var fill: LinearGradient {
        isBlack
            ? LinearGradient(colors: [Color(white: 0.28), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(colors: [Color(white: 0.9), Color(white: 0.99)], startPoint: .top, endPoint: .bottom)
    }
}
