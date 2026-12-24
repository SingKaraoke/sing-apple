import SwiftUI
import SingCore

/// Scrolling note bars from the reference melody, with the singer's live pitch drawn up to the playhead.
public struct PitchGuideView: View {
    var track: PitchTrack
    var time: TimeInterval
    var live: [LivePitchPoint]
    var color: Color
    var score: Int?
    var showScore: Bool
    var scale: CGFloat
    var voices: [LiveVoice]
    var showNames: Bool

    /// With two voices or more, each one gets its own line, dot and name tag in its color.
    public init(track: PitchTrack, time: TimeInterval, live: [LivePitchPoint], color: Color, score: Int?, showScore: Bool, scale: CGFloat = 1, voices: [LiveVoice] = [], showNames: Bool = true) {
        self.track = track
        self.time = time
        self.live = live
        self.color = color
        self.score = score
        self.showScore = showScore
        self.scale = scale
        self.voices = voices
        self.showNames = showNames
    }

    /// A short median drops single-frame tracker spikes, then a moving average shows the trend of the voice, not every wobble.
    static func smooth(_ raw: [LivePitchPoint], window: Int = 9) -> [LivePitchPoint] {
        guard raw.count > 2 else { return raw }
        var pts = raw
        for i in 1..<(raw.count - 1) where raw[i + 1].time - raw[i - 1].time < 0.15 {
            pts[i].midi = [raw[i - 1].midi, raw[i].midi, raw[i + 1].midi].sorted()[1]
        }
        var out: [LivePitchPoint] = []
        out.reserveCapacity(pts.count)
        for i in pts.indices {
            let lo = max(0, i - window / 2), hi = min(pts.count - 1, i + window / 2)
            var sum: Float = 0
            var n: Float = 0
            for j in lo...hi where abs(pts[j].time - pts[i].time) < 0.3 { sum += pts[j].midi; n += 1 }
            out.append(LivePitchPoint(time: pts[i].time, midi: sum / max(n, 1), onTarget: pts[i].onTarget))
        }
        return out
    }

    /// Contiguous pieces are drawn as one contour so slides and held notes read as a single phrase.
    static func phrases(_ notes: ArraySlice<PitchNote>) -> [[PitchNote]] {
        var out: [[PitchNote]] = []
        for n in notes {
            if let last = out.last?.last, abs(n.start - last.end) < 0.02, (last.guess ?? false) == (n.guess ?? false) {
                out[out.count - 1].append(n)
            } else {
                out.append([n])
            }
        }
        return out
    }

    static let past: TimeInterval = 3
    static let future: TimeInterval = 7

    public var body: some View {
        Canvas { ctx, size in
            let playX = size.width * 0.3
            let pps = playX / Self.past
            let low = track.low, high = max(track.high, track.low + 8)
            let barH = max(9 * scale, min(15 * scale, size.height / CGFloat(high - low) * 0.8))
            let several = voices.count >= 2
            func y(_ m: Float) -> CGFloat {
                let f = max(0, min(1, CGFloat((m - low) / (high - low))))
                return size.height - barH / 2 - f * (size.height - barH)
            }
            for k in stride(from: Int(low.rounded(.up)), through: Int(high), by: 1) where k % 12 == 0 || k % 12 == 7 {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y(Float(k))))
                p.addLine(to: CGPoint(x: size.width, y: y(Float(k))))
                ctx.stroke(p, with: .color(.white.opacity(0.06)), lineWidth: 1)
            }
            let phrases = Self.phrases(track.notes(in: (time - Self.past)...(time + Self.future)))
            let style = StrokeStyle(lineWidth: barH, lineCap: .round, lineJoin: .round)
            for phrase in phrases {
                var path = Path()
                for (k, n) in phrase.enumerated() {
                    let p0 = CGPoint(x: playX + CGFloat(n.start - time) * pps, y: y(n.midi))
                    let p1 = CGPoint(x: playX + CGFloat(n.end - time) * pps, y: y(n.finalMidi))
                    if k == 0 { path.move(to: p0) } else { path.addLine(to: p0) }
                    path.addLine(to: p1)
                }
                let startX = playX + CGFloat(phrase[0].start - time) * pps
                let endX = playX + CGFloat(phrase[phrase.count - 1].end - time) * pps
                // A borrowed note (no melody heard there) is a dotted hint of when to sing, not a pitch to match.
                if phrase[0].guess == true {
                    let dots = StrokeStyle(lineWidth: barH * 0.55, lineCap: .round, dash: [0.1, barH * 0.9])
                    ctx.stroke(path, with: .color(.white.opacity(startX < playX ? 0.6 : 0.35)), style: dots)
                    continue
                }
                ctx.stroke(path, with: .color(.white.opacity(0.28)), style: style)
                if startX < playX {
                    var sung = ctx
                    sung.clip(to: Path(CGRect(x: 0, y: 0, width: min(playX, endX + barH), height: size.height)))
                    if several {
                        sung.stroke(path, with: .color(.white.opacity(0.55)), style: style)
                    } else {
                        sung.addFilter(.shadow(color: color.opacity(0.7), radius: 10 * scale))
                        sung.stroke(path, with: .color(color.opacity(0.92)), style: style)
                    }
                }
            }
            func trace(_ pts: [LivePitchPoint]) -> Path {
                var p = Path()
                var last: LivePitchPoint?
                for pt in Self.smooth(pts) where pt.time <= time {
                    let pos = CGPoint(x: playX + CGFloat(pt.time - time) * pps, y: y(pt.midi))
                    if let l = last, pt.time - l.time < 0.15 { p.addLine(to: pos) } else { p.move(to: pos) }
                    last = pt
                }
                return p
            }
            if several {
                for v in voices where v.points.count > 1 {
                    let c = Color(hex: v.colorHex)
                    var line = ctx
                    line.addFilter(.shadow(color: c.opacity(0.7), radius: 6 * scale))
                    line.stroke(trace(v.points), with: .color(c), style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round, lineJoin: .round))
                }
            } else if live.count > 1 {
                var line = ctx
                line.addFilter(.shadow(color: color.opacity(0.8), radius: 8 * scale))
                line.stroke(trace(live), with: .color(.white), style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round, lineJoin: .round))
            }
            var head = Path()
            head.move(to: CGPoint(x: playX, y: 0))
            head.addLine(to: CGPoint(x: playX, y: size.height))
            ctx.stroke(head, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.8), .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)), lineWidth: 2 * scale)
            if several {
                drawVoiceHeads(ctx, size: size, playX: playX, y: y)
            } else if let cur = live.last, time - cur.time < 0.2 {
                let r = 10 * scale
                let dot = Path(ellipseIn: CGRect(x: playX - r, y: y(cur.midi) - r, width: 2 * r, height: 2 * r))
                var g = ctx
                g.addFilter(.shadow(color: color, radius: 16 * scale))
                g.fill(dot, with: .color(cur.onTarget ? color : .white))
            }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08), .init(color: .black, location: 0.92), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
        .overlay(alignment: .topTrailing) {
            if showScore, let score { LivePitchScore(score: score, scale: scale) }
        }
    }

    /// Each singer's dot on the playhead, filled when on the bar and a ring when off, with a name tag
    /// to its right; tags are spread apart so two voices on the same note stay readable.
    private func drawVoiceHeads(_ ctx: GraphicsContext, size: CGSize, playX: CGFloat, y: (Float) -> CGFloat) {
        struct Head { var voice: LiveVoice; var point: LivePitchPoint; var y: CGFloat }
        var heads = voices.compactMap { v -> Head? in
            guard let cur = v.points.last, time - cur.time < 0.25 else { return nil }
            let recent = Self.smooth(Array(v.points.suffix(9)))
            return Head(voice: v, point: cur, y: y(recent.last?.midi ?? cur.midi))
        }
        heads.sort { $0.y < $1.y }
        let r = 9 * scale
        for h in heads {
            let c = Color(hex: h.voice.colorHex)
            let rect = CGRect(x: playX - r, y: h.y - r, width: 2 * r, height: 2 * r)
            var g = ctx
            g.addFilter(.shadow(color: c, radius: (h.point.onTarget ? 16 : 6) * scale))
            if h.point.onTarget {
                g.fill(Path(ellipseIn: rect), with: .color(c))
            } else {
                g.fill(Path(ellipseIn: rect), with: .color(.black.opacity(0.35)))
                g.stroke(Path(ellipseIn: rect.insetBy(dx: 1.5 * scale, dy: 1.5 * scale)), with: .color(c), lineWidth: 3 * scale)
            }
        }
        guard showNames else { return }
        let tagH = 26 * scale, gap = 4 * scale
        var tagY = heads.map(\.y)
        for i in tagY.indices.dropFirst() where tagY[i] - tagY[i - 1] < tagH + gap { tagY[i] = tagY[i - 1] + tagH + gap }
        if let last = tagY.last, last > size.height - tagH / 2 {
            let shift = last - (size.height - tagH / 2)
            tagY = tagY.map { $0 - shift }
        }
        for (i, h) in heads.enumerated() {
            let c = Color(hex: h.voice.colorHex)
            var label = [h.voice.emoji, h.voice.name].compactMap { $0 }.joined(separator: " ")
            if showScore, let s = h.voice.score { label += "  \(s)" }
            let text = ctx.resolve(Text(label).font(.system(size: 16 * scale, weight: .bold, design: .rounded)).foregroundStyle(.black.opacity(0.85)))
            let w = text.measure(in: CGSize(width: 400 * scale, height: tagH)).width + 18 * scale
            let rect = CGRect(x: playX + r + 10 * scale, y: tagY[i] - tagH / 2, width: w, height: tagH)
            ctx.fill(Path(roundedRect: rect, cornerRadius: tagH / 2), with: .color(c))
            ctx.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
        }
    }
}

/// The share of notes sung right so far, in the corner of the guide.
struct LivePitchScore: View {
    var score: Int
    var scale: CGFloat

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text("\(score)").font(.system(size: 36 * scale, weight: .black, design: .rounded)).contentTransition(.numericText())
            Text("on pitch").font(.system(size: 15 * scale, weight: .semibold)).opacity(0.7)
        }
        .animation(.snappy, value: score)
        .padding(.trailing, 140 * scale)
    }
}
