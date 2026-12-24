import SwiftUI

/// Slowly drifting soft blobs in the artwork colors, cross-fading when the palette changes.
public struct BlobBackground: View {
    var colors: [Color]
    var base: Color
    var period: Double
    var dim: Double
    /// Freeze the motion (nothing playing, or the window is in the background) so it costs nothing.
    var still: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.offscreenRender) private var offscreen

    public init(colors: [Color], base: Color = .black, period: Double = 28, dim: Double = 0.3, still: Bool = false) {
        self.still = still
        self.colors = colors.isEmpty ? [.orange, .red, .yellow, .purple] : colors
        self.base = base
        self.period = max(4, period)
        self.dim = dim
    }

    static let seeds: [(x: Double, y: Double, r: Double, fx: Double, fy: Double, phase: Double)] = [
        (0.15, 0.10, 0.75, 1.0, 0.8, 0.0),
        (0.85, 0.15, 0.70, 0.7, 1.1, 1.7),
        (0.30, 0.85, 0.65, 1.2, 0.9, 3.1),
        (0.80, 0.80, 0.60, 0.9, 1.3, 4.4),
        (0.50, 0.45, 0.50, 1.4, 0.6, 2.2),
    ]

    public var body: some View {
        Group {
            if offscreen { flat } else { BlobLayers(colors: colors, base: base, period: period, still: still || reduceMotion) }
        }
        .overlay(Color.black.opacity(dim))
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var flat: some View {
        GeometryReader { g in
            let unit = max(g.size.width, g.size.height)
            ZStack {
                base
                ForEach(Array(Self.seeds.enumerated()), id: \.offset) { i, s in
                    let d = unit * (s.r + 0.3), c = colors[i % colors.count]
                    Circle()
                        .fill(RadialGradient(stops: BlobLayerView.profile.map { .init(color: c.opacity($0.1), location: $0.0) }, center: .center, startRadius: 0, endRadius: d / 2))
                        .frame(width: d, height: d)
                        .position(x: g.size.width * s.x, y: g.size.height * s.y)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
    }
}

#Preview {
    BlobBackground(colors: SingTheme.ember.blobs, base: SingTheme.ember.background)
}
