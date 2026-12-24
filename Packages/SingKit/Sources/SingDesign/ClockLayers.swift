import QuartzCore
import SingCore
import SwiftUI

#if os(macOS)
import AppKit
private typealias PlatformFont = NSFont
#else
import UIKit
private typealias PlatformFont = UIFont
#endif

/// A view whose layers follow the song on every frame. Nothing here goes through SwiftUI's update and layout,
/// which would walk the whole window each time a word fills a little more.
class ClockLayerView: BackdropView {
    private var link: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        root.masksToBounds = false
        #if !os(macOS)
        clipsToBounds = false
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Layers follow the frame's own time; no implicit animation.
    func step() {}

    #if os(macOS)
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); connect() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); arrange() }
    var pixelScale: CGFloat { window?.backingScaleFactor ?? 2 }
    #else
    override func didMoveToWindow() { super.didMoveToWindow(); connect() }
    var pixelScale: CGFloat { max(1, traitCollection.displayScale) }
    #endif

    private func connect() {
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let target = LinkTarget(self)
        #if os(macOS)
        let l = displayLink(target: target, selector: #selector(LinkTarget.fire))
        #else
        let l = CADisplayLink(target: target, selector: #selector(LinkTarget.fire))
        #endif
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
        refresh()
    }

    func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        step()
        CATransaction.commit()
    }

    /// The link keeps its target alive: this lets the view go, and stops with it.
    private final class LinkTarget: NSObject {
        weak var view: ClockLayerView?
        init(_ v: ClockLayerView) { view = v }
        @MainActor @objc func fire(_ l: CADisplayLink) {
            guard let view, view.window != nil else { l.invalidate(); return }
            view.refresh()
        }
    }
}

// MARK: The word being sung

/// The bright copy of a word and its glow, uncovered from left to right.
final class WipeLayerView: ClockLayerView {
    static let room: CGFloat = 32
    private let bright = CALayer(), halo = CALayer()
    private let brightMask = CAGradientLayer(), haloMask = CAGradientLayer()
    var progress: () -> Double = { 0 }
    private var key: AnyHashable?

    override init(frame: CGRect) {
        super.init(frame: frame)
        for (l, m) in [(halo, haloMask), (bright, brightMask)] {
            m.startPoint = CGPoint(x: 0, y: 0.5)
            m.endPoint = CGPoint(x: 1, y: 0.5)
            let on = CGColor(gray: 0, alpha: 1), off = CGColor(gray: 0, alpha: 0)
            m.colors = [on, on, off, off]
            l.mask = m
            l.contentsGravity = .resize
            root.addSublayer(l)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(text: String, font: Font, sung: Color, glow: Color, scale: CGFloat) {
        let new = AnyHashable([AnyHashable(text), AnyHashable(font), AnyHashable(sung), AnyHashable(glow), AnyHashable(scale)])
        guard new != key else { return }
        key = new
        bright.contents = Self.picture(Text(text).font(font).foregroundStyle(sung).fixedSize(), scale)
        halo.contents = Self.picture(Text(text).font(font).foregroundStyle(glow).fixedSize().padding(Self.room).blur(radius: Self.room / 2), 1)
    }

    private static func picture(_ v: some View, _ scale: CGFloat) -> CGImage? {
        let r = ImageRenderer(content: v)
        r.scale = scale
        return r.cgImage
    }

    override func arrange() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bright.frame = bounds
        halo.frame = bounds.insetBy(dx: -Self.room, dy: -Self.room)
        brightMask.frame = bright.bounds
        haloMask.frame = halo.bounds
        step()
        CATransaction.commit()
    }

    override func step() {
        let p = max(0, min(1, progress())), w = Double(bounds.width)
        guard w > 1 else { return }
        func uncover(_ m: CAGradientLayer, inset: Double, feather: Double) {
            let edge = w * feather, reach = inset + (w + edge) * p, total = w + inset * 2
            m.locations = [0, NSNumber(value: max(0, min(1, (reach - edge) / total))), NSNumber(value: max(0, min(1, reach / total))), 1]
        }
        uncover(brightMask, inset: 0, feather: 0.18)
        uncover(haloMask, inset: Double(Self.room), feather: 0.25)
        halo.opacity = Float(0.5 * min(1, p * 6))
    }
}

struct WipeLayers: BackdropRepresentable {
    var text: String
    var font: Font
    var sung: Color
    var glow: Color
    var progress: () -> Double
    @Environment(\.displayScale) private var displayScale

    func make() -> WipeLayerView { WipeLayerView(frame: .zero) }
    func apply(_ v: WipeLayerView) {
        v.progress = progress
        v.show(text: text, font: font, sung: sung, glow: glow, scale: max(1, displayScale))
        v.refresh()
    }
}

// MARK: Pitch guide

/// The same drawing as `PitchGuideView`, made of shapes that are drawn once and slid along with the song.
final class PitchGuideLayerView: ClockLayerView {
    struct Style: Equatable {
        var color: CGColor
        var scale: CGFloat
        var showScore: Bool
        var showNames: Bool
    }

    private final class Phrase {
        let start: Double, end: Double
        let base = CAShapeLayer(), sung = CAShapeLayer()
        init(start: Double, end: Double) { self.start = start; self.end = end }
    }

    private final class Voice {
        let line = CAShapeLayer(), dot = CAShapeLayer(), tag = CATextLayer(), plate = CALayer()
        var last: LivePitchPoint?
        var count = 0
        var label = ""
    }

    private let grid = CAShapeLayer(), ahead = CALayer(), past = CALayer(), pastSlide = CALayer(), live = CALayer(), playhead = CAGradientLayer(), marks = CALayer()
    private let edges = CAGradientLayer()
    private var phrases: [Phrase] = []
    private var shown: Set<Int> = []
    private var voices: [String: Voice] = [:]
    private var track: PitchTrack?
    private var style: Style?
    private var laidOut = CGSize.zero
    private var barH: CGFloat = 0
    private var several = false
    var clock: () -> TimeInterval = { 0 }
    var points: () -> [LivePitchPoint] = { [] }
    var singers: () -> [LiveVoice] = { [] }

    override init(frame: CGRect) {
        super.init(frame: frame)
        past.masksToBounds = true
        past.addSublayer(pastSlide)
        for l in [grid, ahead, past, live, playhead, marks] { root.addSublayer(l) }
        grid.strokeColor = CGColor(gray: 1, alpha: 0.06)
        let clear = CGColor(gray: 1, alpha: 0)
        playhead.colors = [clear, CGColor(gray: 1, alpha: 0.8), clear]
        edges.startPoint = CGPoint(x: 0, y: 0.5)
        edges.endPoint = CGPoint(x: 1, y: 0.5)
        edges.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
        edges.locations = [0, 0.08, 0.92, 1]
        root.mask = edges
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(track t: PitchTrack, style s: Style) {
        guard t != track || s != style else { return }
        track = t
        style = s
        laidOut = .zero
        arrange()
    }

    private var playX: CGFloat { bounds.width * 0.3 }
    private var pps: CGFloat { playX / PitchGuideView.past }

    private func y(_ m: Float) -> CGFloat {
        guard let track else { return 0 }
        let low = track.low, high = max(track.high, track.low + 8)
        let f = max(0, min(1, CGFloat((m - low) / (high - low))))
        return bounds.height - barH / 2 - f * (bounds.height - barH)
    }

    override func arrange() {
        guard let track, let style, bounds.size != laidOut, bounds.width > 1, bounds.height > 1 else { return }
        laidOut = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let s = style.scale, h = bounds.height, high = max(track.high, track.low + 8)
        barH = max(9 * s, min(15 * s, h / CGFloat(high - track.low) * 0.8))
        edges.frame = bounds
        past.frame = CGRect(x: 0, y: -40 * s, width: playX, height: h + 80 * s)
        playhead.frame = CGRect(x: playX - s, y: 0, width: 2 * s, height: h)
        let lines = CGMutablePath()
        for k in stride(from: Int(track.low.rounded(.up)), through: Int(high), by: 1) where k % 12 == 0 || k % 12 == 7 {
            lines.move(to: CGPoint(x: 0, y: y(Float(k))))
            lines.addLine(to: CGPoint(x: bounds.width, y: y(Float(k))))
        }
        grid.path = lines
        grid.lineWidth = 1

        phrases.forEach { $0.base.removeFromSuperlayer(); $0.sung.removeFromSuperlayer() }
        shown = []
        phrases = PitchGuideView.phrases(track.notes[...]).map { notes in
            let p = Phrase(start: notes[0].start, end: notes[notes.count - 1].end)
            let path = CGMutablePath()
            for (k, n) in notes.enumerated() {
                let a = CGPoint(x: CGFloat(n.start - p.start) * pps, y: y(n.midi)), b = CGPoint(x: CGFloat(n.end - p.start) * pps, y: y(n.finalMidi))
                if k == 0 { path.move(to: a) } else { path.addLine(to: a) }
                path.addLine(to: b)
            }
            // A borrowed note (no melody heard there) is a dotted hint of when to sing, not a pitch to match.
            let guess = notes[0].guess == true
            for l in [p.base, p.sung] {
                l.path = path
                l.fillColor = nil
                l.lineCap = .round
                l.lineJoin = .round
                l.lineWidth = guess ? barH * 0.55 : barH
                if guess { l.lineDashPattern = [0.1, NSNumber(value: Double(barH) * 0.9)] }
                l.contentsScale = pixelScale
                l.position = CGPoint(x: CGFloat(p.start) * pps, y: 0)
            }
            p.base.strokeColor = CGColor(gray: 1, alpha: guess ? 0.35 : 0.28)
            p.sung.position.y = 40 * s
            paint(p, guess: guess)
            return p
        }
        voices.values.forEach { v in [v.line, v.dot, v.plate].forEach { $0.removeFromSuperlayer() } }
        voices = [:]
        step()
    }

    private func paint(_ p: Phrase, guess: Bool) {
        guard let style else { return }
        if guess || several {
            p.sung.strokeColor = CGColor(gray: 1, alpha: guess ? 0.6 : 0.55)
            p.sung.shadowOpacity = 0
        } else {
            p.sung.strokeColor = style.color.copy(alpha: 0.92)
            p.sung.shadowColor = style.color
            p.sung.shadowOpacity = 0.7
            p.sung.shadowRadius = 10 * style.scale / 2
            p.sung.shadowOffset = .zero
        }
    }

    override func step() {
        guard track != nil, let style, barH > 0 else { return }
        let t = clock(), slide = playX - CGFloat(t) * pps
        for l in [ahead, pastSlide, live] { l.position = CGPoint(x: slide, y: 0) }

        let voiced = singers()
        if several != (voiced.count >= 2) {
            several = voiced.count >= 2
            for p in phrases { paint(p, guess: p.base.lineDashPattern != nil) }
        }
        let from = t - PitchGuideView.past - 0.5, to = t + PitchGuideView.future + 0.5
        var visible: Set<Int> = []
        var i = phrases.partitionPoint { $0.end >= from }
        while i < phrases.count, phrases[i].start <= to { visible.insert(i); i += 1 }
        if visible != shown {
            for k in shown.subtracting(visible) { phrases[k].base.removeFromSuperlayer(); phrases[k].sung.removeFromSuperlayer() }
            for k in visible.subtracting(shown) { ahead.addSublayer(phrases[k].base); pastSlide.addSublayer(phrases[k].sung) }
            shown = visible
        }

        let lines: [LiveVoice] = several ? voiced : [LiveVoice(id: "", name: "", colorHex: "", points: points())]
        for id in voices.keys where !lines.contains(where: { $0.id == id }) {
            if let v = voices.removeValue(forKey: id) { [v.line, v.dot, v.plate].forEach { $0.removeFromSuperlayer() } }
        }
        var heads: [(voice: Voice, y: CGFloat)] = []
        for l in lines {
            let color = several ? Color(hex: l.colorHex).resolve(in: EnvironmentValues()).cgColor : style.color
            let v = voices[l.id] ?? add(l.id, color: color)
            if v.last != l.points.last || v.count != l.points.count {
                v.last = l.points.last
                v.count = l.points.count
                v.line.path = trace(PitchGuideView.smooth(l.points))
            }
            guard let cur = l.points.last, t - cur.time < (several ? 0.25 : 0.2), t >= cur.time - 0.5 else { v.dot.isHidden = true; v.plate.isHidden = true; continue }
            let at = several ? y(PitchGuideView.smooth(Array(l.points.suffix(9))).last?.midi ?? cur.midi) : y(cur.midi)
            v.dot.isHidden = false
            v.dot.position = CGPoint(x: playX, y: at)
            v.dot.shadowRadius = (cur.onTarget ? 16 : 6) * style.scale / 2
            v.dot.fillColor = several ? (cur.onTarget ? color : CGColor(gray: 0, alpha: 0.35)) : (cur.onTarget ? color : CGColor(gray: 1, alpha: 1))
            v.dot.lineWidth = several && !cur.onTarget ? 3 * style.scale : 0
            if several, style.showNames {
                var label = [l.emoji, l.name].compactMap { $0 }.joined(separator: " ")
                if style.showScore, let s = l.score { label += "  \(s)" }
                write(label, on: v, color: color)
                heads.append((v, at))
            }
        }
        spread(heads)
    }

    private func add(_ id: String, color: CGColor) -> Voice {
        let v = Voice(), s = style?.scale ?? 1, r = (several ? 9 : 10) * s
        v.line.fillColor = nil
        v.line.lineWidth = 4 * s
        v.line.lineCap = .round
        v.line.lineJoin = .round
        v.line.strokeColor = several ? color : CGColor(gray: 1, alpha: 1)
        v.line.contentsScale = pixelScale
        v.dot.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
        v.dot.strokeColor = color
        v.dot.contentsScale = pixelScale
        for l in [v.line, v.dot] {
            l.shadowColor = color
            l.shadowOpacity = 0.8
            l.shadowRadius = 4 * s
            l.shadowOffset = .zero
        }
        v.plate.backgroundColor = color
        v.plate.isHidden = true
        v.plate.addSublayer(v.tag)
        live.addSublayer(v.line)
        marks.addSublayer(v.dot)
        marks.addSublayer(v.plate)
        voices[id] = v
        return v
    }

    private func trace(_ pts: [LivePitchPoint]) -> CGPath {
        let path = CGMutablePath()
        var last: LivePitchPoint?
        for p in pts {
            let at = CGPoint(x: CGFloat(p.time) * pps, y: y(p.midi))
            if let l = last, p.time - l.time < 0.15 { path.addLine(to: at) } else { path.move(to: at) }
            last = p
        }
        return path
    }

    private func write(_ label: String, on v: Voice, color: CGColor) {
        v.plate.isHidden = false
        guard label != v.label, let style else { return }
        v.label = label
        let base = PlatformFont.systemFont(ofSize: 16 * style.scale, weight: .bold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { d -> PlatformFont? in PlatformFont(descriptor: d, size: base.pointSize) } ?? base
        #if os(macOS)
        let ink = NSColor(white: 0, alpha: 0.85)
        #else
        let ink = UIColor(white: 0, alpha: 0.85)
        #endif
        let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: ink])
        let size = text.size(), h = 26 * style.scale
        v.tag.string = text
        v.tag.contentsScale = pixelScale
        v.plate.bounds = CGRect(x: 0, y: 0, width: size.width + 18 * style.scale, height: h)
        v.plate.cornerRadius = h / 2
        v.tag.frame = CGRect(x: 9 * style.scale, y: (h - size.height) / 2, width: size.width + 2, height: size.height)
    }

    /// Name tags are spread apart so two voices on the same note stay readable.
    private func spread(_ heads: [(voice: Voice, y: CGFloat)]) {
        guard !heads.isEmpty, let style else { return }
        let sorted = heads.sorted { $0.y < $1.y }, h = 26 * style.scale, gap = 4 * style.scale
        var at = sorted.map(\.y)
        for i in at.indices.dropFirst() where at[i] - at[i - 1] < h + gap { at[i] = at[i - 1] + h + gap }
        let over = max(0, (at.last ?? 0) - (bounds.height - h / 2))
        for (i, head) in sorted.enumerated() {
            let w = head.voice.plate.bounds.width
            head.voice.plate.position = CGPoint(x: playX + 19 * style.scale + w / 2, y: at[i] - over)
        }
    }
}

private extension Array {
    /// The first index for which `test` holds, when it is false then true along the array.
    func partitionPoint(_ test: (Element) -> Bool) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if test(self[mid]) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}

struct PitchGuideLayers: BackdropRepresentable {
    var track: PitchTrack
    var color: Color
    var scale: CGFloat
    var showScore: Bool
    var showNames: Bool
    var clock: () -> TimeInterval
    var points: () -> [LivePitchPoint]
    var singers: () -> [LiveVoice]
    @Environment(\.self) private var env

    func make() -> PitchGuideLayerView { PitchGuideLayerView(frame: .zero) }
    func apply(_ v: PitchGuideLayerView) {
        v.clock = clock
        v.points = points
        v.singers = singers
        v.update(track: track, style: .init(color: color.resolve(in: env).cgColor, scale: scale, showScore: showScore, showNames: showNames))
    }
}
