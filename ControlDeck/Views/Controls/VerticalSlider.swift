import SwiftUI

/// Control Center–style fat vertical slider. Drag is relative (no jump on click),
/// scroll wheel / trackpad also adjusts it.
struct VerticalSlider: View {
    @Binding var value: Double
    var symbol: (Double) -> String
    var tint: Color = .primary
    var height: CGFloat = 132
    var width: CGFloat = 50
    /// Called for a click (not a drag) on the icon at the bottom of the bar.
    var onSymbolTap: (() -> Void)? = nil
    /// Optional real-time level (0…1) drawn over the fill, e.g. mic input.
    var liveLevel: Double? = nil

    @Environment(\.isEnabled) private var isEnabled
    @State private var dragStart: Double?

    private let corner: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .bottom) {
                Rectangle().fill(Color.secondary.opacity(0.18))
                Rectangle().fill(tint.opacity(isEnabled ? 0.9 : 0.35))
                    .frame(height: h * value)
                if let liveLevel {
                    Rectangle().fill(Color.white.opacity(0.5))
                        .frame(height: h * min(max(liveLevel, 0), 1))
                }
                Image(systemName: symbol(value))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(iconStyle)
                    .padding(.bottom, 11)
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard isEnabled else { return }
                        if dragStart == nil { dragStart = value }
                        value = clamp((dragStart ?? value) - g.translation.height / h)
                    }
                    .onEnded { g in
                        defer { dragStart = nil }
                        let isClick = abs(g.translation.height) < 3 && abs(g.translation.width) < 3
                        if isClick, g.startLocation.y > h - 36, let onSymbolTap {
                            if let start = dragStart { value = start }   // a click shouldn't nudge the level
                            onSymbolTap()
                        }
                    }
            )
            .background(ScrollWheelCatcher { dy in
                guard isEnabled else { return }
                value = clamp(value + dy / 300)
            })
        }
        .frame(width: width, height: height)
        .opacity(isEnabled ? 1 : 0.5)
        .animation(.easeOut(duration: 0.08), value: value)
    }

    /// Icon sits on the fill once the fill reaches it, so invert it there.
    private var iconStyle: Color {
        guard value * height > 30 else { return .secondary }
        return tint == .primary ? Color(nsColor: .windowBackgroundColor) : .white
    }

    private func clamp(_ v: Double) -> Double { max(0, min(1, v)) }
}

/// Forwards scroll-wheel deltas from an NSView (SwiftUI has no scroll-wheel event on macOS 14).
struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (Double) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onScroll = onScroll
    }

    /// SwiftUI content above this view gets hit-tested first, so scrollWheel(with:) never arrives.
    /// Instead, watch scroll events app-wide and consume the ones that land inside our frame.
    final class CatcherView: NSView {
        var onScroll: ((Double) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                // Finger/wheel up = level up, regardless of the natural-scrolling setting.
                var dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
                if event.isDirectionInvertedFromDevice { dy = -dy }
                self.onScroll?(Double(dy))
                return nil
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }   // never steal clicks/drags

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
