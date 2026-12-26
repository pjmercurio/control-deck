import SwiftUI
import AppKit

/// Drum Set section body: a rock kit drawn as a glowing neon sign (pink kick, cyan snare, purple toms, yellow cymbals,
/// white stands), the same in every theme. Clicking a piece plays it on mouse-down and makes its
/// tube flare brighter for a moment.
struct DrumSetContent: View {
    @Environment(\.panelSkin) private var skin
    @State private var hits: [DrumSynth.Piece: Int] = [:]
    @State private var keyMonitor: Any?

    /// Keys along the bottom row, left to right under the kit, plus R for the open hi-hat (not shown).
    private static let keys: [(key: Character, piece: DrumSynth.Piece, x: CGFloat)] = [
        ("f", .hiHat, 45), ("c", .snare, 68), ("v", .snare, 86), ("d", .splash, 102), ("g", .highTom, 119), ("b", .kick, 151), ("y", .ride, 168),
        ("h", .midTom, 184), ("n", .floorTom, 235), ("j", .crash, 262),
    ]
    private static let hiddenKeys: [Character: DrumSynth.Piece] = ["r": .openHiHat]

    var body: some View {
        // White stands vanish on the light brushed-metal surface, so they go dark there.
        let stand = skin == .metal ? Color(white: 0.3) : Color.white
        ZStack {
            DrumKitArt(hits: hits, standColor: stand) { piece in
                InstrumentKeys.used(.drums)
                play(piece)
            }

            ForEach(Self.keys, id: \.key) { entry in
                Text(String(entry.key).uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Neon.color(entry.piece))
                    .shadow(color: Neon.color(entry.piece).opacity(0.7), radius: 3)
                    .position(x: entry.x, y: 189)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: DrumKitArt.size.width, height: DrumKitArt.size.height)
        // The drawing only spans x 14…294, so it fits the 292 pt column; laying it out at that
        // width keeps it from widening the panel.
        .frame(width: ControlPanelView.contentWidth)
        .frame(maxWidth: .infinity)
        .onAppear(perform: startKeys)
        .onDisappear(perform: stopKeys)
    }

    private func play(_ piece: DrumSynth.Piece) {
        hits[piece, default: 0] += 1
        DrumSynth.shared.hit(piece)
    }

    /// Plays pieces from the keyboard while the panel is in front, except while typing in a text
    /// field (Quick Note, timer minutes) or holding a modifier for a shortcut.
    private func startKeys() {
        InstrumentKeys.appeared(.drums)
        DrumSynth.shared.preload()
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard InstrumentKeys.owns(.drums), !event.isARepeat,
                  event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                  !(event.window?.firstResponder is NSText),
                  let key = event.charactersIgnoringModifiers?.lowercased().first,
                  let piece = Self.keys.first(where: { $0.key == key })?.piece ?? Self.hiddenKeys[key]
            else { return event }
            play(piece)
            return nil
        }
    }

    private func stopKeys() {
        InstrumentKeys.disappeared(.drums)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

