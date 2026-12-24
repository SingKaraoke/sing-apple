import QuartzCore
import SwiftUI

#if os(macOS)
import AppKit
class BackdropView: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); arrange() }
    var root: CALayer { layer! }
    func arrange() {}
}
protocol BackdropRepresentable: NSViewRepresentable {
    associatedtype V: BackdropView
    @MainActor func make() -> V
    @MainActor func apply(_ v: V)
}
extension BackdropRepresentable {
    @MainActor func makeNSView(context: Context) -> V { let v = make(); apply(v); return v }
    @MainActor func updateNSView(_ v: V, context: Context) { apply(v) }
}
#else
import UIKit
class BackdropView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); arrange() }
    var root: CALayer { layer }
    func arrange() {}
}
protocol BackdropRepresentable: UIViewRepresentable {
    associatedtype V: BackdropView
    @MainActor func make() -> V
    @MainActor func apply(_ v: V)
}
extension BackdropRepresentable {
    @MainActor func makeUIView(context: Context) -> V { let v = make(); apply(v); return v }
    @MainActor func updateUIView(_ v: V, context: Context) { apply(v) }
}
#endif

/// An endless sine on one layer property, run by the window server: the app does no work per frame.
@MainActor
func sineAnimation(_ keyPath: String, center: Double, amplitude: Double, period: Double, phase: Double) -> CAAnimation {
    let a = CAKeyframeAnimation(keyPath: keyPath)
    let steps = 48
    a.values = (0...steps).map { center + amplitude * sin(Double($0) / Double(steps) * 2 * .pi + phase) }
    a.calculationMode = .linear
    a.duration = period
    a.repeatCount = .infinity
    a.isRemovedOnCompletion = false
    // Phase follows the wall clock, so rebuilding the animation after a resize never makes it jump.
    a.timeOffset = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
    a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
    return a
}

extension CALayer {
    /// Freezes every animation below this layer where it stands, or lets them run again.
    func setFrozen(_ frozen: Bool) {
        if frozen, speed != 0 {
            let t = convertTime(CACurrentMediaTime(), from: nil)
            speed = 0
            timeOffset = t
        } else if !frozen, speed == 0 {
            let t = timeOffset
            speed = 1
            timeOffset = 0
            beginTime = 0
            beginTime = convertTime(CACurrentMediaTime(), from: nil) - t
        }
    }
}

// MARK: Blobs

final class BlobLayerView: BackdropView {
    private var blobs: [CAGradientLayer] = []
    private var laidOut: CGSize = .zero
    private var colors: [CGColor] = []
    private var period = 0.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        for _ in BlobBackground.seeds {
            let g = CAGradientLayer()
            g.type = .radial
            g.startPoint = CGPoint(x: 0.5, y: 0.5)
            g.endPoint = CGPoint(x: 1, y: 1)
            g.locations = Self.profile.map { NSNumber(value: $0.0) }
            g.actions = ["position": NSNull(), "bounds": NSNull(), "colors": NSNull(), "transform": NSNull()]
            root.addSublayer(g)
            blobs.append(g)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A disc blurred by 9% of the screen: solid in the middle, then a soft S-shaped edge.
    static let profile: [(Double, Double)] = [(0, 0.85), (0.28, 0.84), (0.42, 0.76), (0.54, 0.6), (0.64, 0.42), (0.74, 0.25), (0.84, 0.11), (0.93, 0.03), (1, 0)]

    func update(colors new: [CGColor], base: CGColor, period p: Double, still: Bool) {
        let first = colors.isEmpty
        if new != colors {
            colors = new
            for (i, g) in blobs.enumerated() {
                let c = new[i % new.count]
                let to = Self.profile.map { c.copy(alpha: $0.1) ?? c }
                if !first {
                    let a = CABasicAnimation(keyPath: "colors")
                    a.fromValue = g.presentation()?.colors ?? g.colors
                    a.toValue = to
                    a.duration = 1.6
                    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    g.add(a, forKey: "colors")
                }
                g.colors = to
            }
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(first ? 0 : 1.6)
        root.backgroundColor = base
        CATransaction.commit()
        if p != period { period = p; laidOut = .zero; arrange() }
        root.setFrozen(still)
    }

    override func arrange() {
        let size = bounds.size
        guard size != laidOut, size.width > 1, size.height > 1, period > 0 else { return }
        laidOut = size
        let unit = Double(max(size.width, size.height))
        for (i, s) in BlobBackground.seeds.enumerated() {
            let g = blobs[i]
            let d = unit * (s.r + 0.3)
            g.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            g.position = CGPoint(x: size.width * s.x, y: size.height * s.y)
            g.add(sineAnimation("position.x", center: size.width * s.x, amplitude: size.width * 0.18, period: period / s.fx, phase: s.phase), forKey: "x")
            g.add(sineAnimation("position.y", center: size.height * s.y, amplitude: size.height * 0.16, period: period / s.fy, phase: s.phase * 1.3 + .pi / 2), forKey: "y")
            g.add(sineAnimation("transform.scale", center: 1, amplitude: 0.12, period: period / 0.7, phase: s.phase), forKey: "s")
        }
    }
}

struct BlobLayers: BackdropRepresentable {
    var colors: [Color]
    var base: Color
    var period: Double
    var still: Bool
    @Environment(\.self) private var env

    func make() -> BlobLayerView { BlobLayerView(frame: .zero) }
    func apply(_ v: BlobLayerView) {
        v.update(colors: colors.map { $0.resolve(in: env).cgColor }, base: base.resolve(in: env).cgColor, period: period, still: still)
    }
}

// MARK: Spotlights

/// Three soft beams swinging from the ceiling, drawn once and turned by the window server.
final class SpotlightLayerView: BackdropView {
    private var beams: [CALayer] = []
    private var laidOut: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        let warm = Self.beam(r: 0.95, g: 0.65, b: 0.25), pale = Self.beam(r: 1, g: 0.83, b: 0.54)
        for i in 0..<3 {
            let l = CALayer()
            l.contents = i == 1 ? pale : warm
            l.anchorPoint = CGPoint(x: 0.5, y: 0)
            l.actions = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull()]
            root.addSublayer(l)
            beams.append(l)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    static func beam(r: Double, g: Double, b: Double) -> CGImage? {
        let w = 192, h = 384
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let v = (Double(y) + 0.5) / Double(h)
            let half = 0.03 + 0.4 * v, soft = 0.05 + 0.03 * v
            for x in 0..<w {
                let d = abs((Double(x) + 0.5) / Double(w) - 0.5)
                let k = max(0, min(1, (half + soft - d) / (2 * soft)))
                let a = 0.2 * (1 - v) * k * k * (3 - 2 * k) * min(1, v * 12)
                let i = (y * w + x) * 4
                px[i] = UInt8(r * a * 255); px[i + 1] = UInt8(g * a * 255); px[i + 2] = UInt8(b * a * 255); px[i + 3] = UInt8(a * 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    override func arrange() {
        let size = bounds.size
        guard size != laidOut, size.width > 1, size.height > 1 else { return }
        laidOut = size
        for (i, l) in beams.enumerated() {
            l.bounds = CGRect(x: 0, y: 0, width: size.width * 0.3, height: size.height * 1.3)
            l.position = CGPoint(x: size.width * (0.2 + 0.3 * Double(i)), y: -size.height * 0.08)
            l.add(sineAnimation("transform.rotation.z", center: 0, amplitude: -0.32, period: 2 * .pi * (11 + Double(i) * 3), phase: Double(i) * 2.1), forKey: "swing")
        }
    }
}

struct SpotlightLayers: BackdropRepresentable {
    var still: Bool
    func make() -> SpotlightLayerView { SpotlightLayerView(frame: .zero) }
    func apply(_ v: SpotlightLayerView) { v.root.setFrozen(still) }
}

private struct OffscreenRenderKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Set by the snapshot tests: ImageRenderer cannot draw layer-backed views.
    var offscreenRender: Bool {
        get { self[OffscreenRenderKey.self] }
        set { self[OffscreenRenderKey.self] = newValue }
    }
}
