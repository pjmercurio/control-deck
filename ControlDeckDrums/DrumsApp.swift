import SwiftUI
import AVFoundation

/// iPhone companion: just the neon drum kit, full screen in landscape. The Action Button opens it
/// through the "Open Drums" control or App Shortcut (see OpenDrumsIntent).
@main
struct DrumsApp: App {
    init() {
        let session = AVAudioSession.sharedInstance()
        // Playback plays through the Ring/Silent switch; mixing lets you drum along to music.
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        // Short buffers keep the delay between a tap and its sound low.
        try? session.setPreferredIOBufferDuration(0.005)
        try? session.setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            DrumScreen()
        }
    }
}

struct DrumScreen: View {
    @State private var hits: [DrumSynth.Piece: Int] = [:]
    private let haptics = UIImpactFeedbackGenerator(style: .light)
    /// Room left at each side for the Dynamic Island and the screen's rounded corners.
    private static let sideInset: CGFloat = 64
    private static let topInset: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let size = DrumKitArt.size
            // In the kit's own space, the drawing spans x 14…294 and y 0…176, where the legs end.
            let drawn = CGRect(x: 14, y: 0, width: 280, height: 176)
            // As large as the full screen's height allows (keeping clear of the Dynamic Island
            // at the sides), with the legs standing on the bottom edge.
            let scale = min((geo.size.width - 2 * Self.sideInset) / drawn.width,
                            (geo.size.height - Self.topInset) / drawn.height)
            DrumKitArt(hits: hits) { piece in
                hits[piece, default: 0] += 1
                DrumSynth.shared.hit(piece)
                haptics.impactOccurred(intensity: piece == .kick ? 1 : 0.6)
            }
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: size.width * scale, height: size.height * scale, alignment: .topLeading)
            .offset(x: (geo.size.width - drawn.width * scale) / 2 - drawn.minX * scale,
                    y: geo.size.height - drawn.maxY * scale)
        }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            haptics.prepare()
            DrumSynth.shared.preload()
        }
    }
}
