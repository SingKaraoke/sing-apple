import SwiftUI
import SingCore

/// The end-of-song scene: light gathers to the jingle, bursts as the score lands, then the details arrive one by one.
struct ScoreRevealStage: View {
    var result: PerformanceResult
    var settings: TVDisplaySettings
    var scale: CGFloat
    var clockOffset: TimeInterval = 0
    @Environment(\.singTheme) private var theme
    @State private var ring: CGRect = .zero
    @State private var area: CGRect = .zero

    private var color: Color { result.singers.first?.color ?? theme.accent }
    private var immersive: Bool { settings.immersiveReveal }

    var body: some View {
        SettlingTimeline(until: result.endedAt.addingTimeInterval(9 - clockOffset)) { date in
            let t = date.addingTimeInterval(clockOffset).timeIntervalSince(result.endedAt) + (immersive ? 0 : ScoreShow.burst - 0.4)
            ZStack {
                if immersive {
                    ScoreShowEffects(start: result.endedAt, clockOffset: clockOffset, key: result.entryID, tier: ScoreShow.tier(result.grade),
                                     colors: ScoreShow.palette(result, theme: theme), confetti: settings.showConfetti, scale: scale,
                                     focus: ScoreShow.focus(of: ring, in: area, fallback: UnitPoint(x: settings.showScoreDetails && result.total != nil ? 0.3 : 0.5, y: 0.5)))
                        .padding(.horizontal, -140 * scale)
                        .padding(.vertical, -80 * scale)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area = $0 }
                } else if settings.showConfetti, (result.total ?? 0) >= 60 {
                    Confetti(elapsed: t - ScoreShow.burst, colors: [color, theme.accent, theme.accentSoft, .white, .yellow], scale: scale)
                }
                HStack(alignment: .center, spacing: 90 * scale) {
                    left(t)
                        .frame(width: 620 * scale)
                    if settings.showScoreDetails, result.total != nil {
                        right(t)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(immersive ? ScoreShow.shake(t, scale: scale) : .zero)
                if let url = result.shareURL {
                    HStack(spacing: 16 * scale) {
                        VStack(alignment: .trailing, spacing: 4 * scale) {
                            Text("Take your performance home").font(.system(size: 24 * scale, weight: .semibold))
                            Text("Scan on the same Wi-Fi").font(.system(size: 19 * scale)).opacity(0.7)
                        }
                        QRCodeView(url).padding(10 * scale).background(.white, in: RoundedRectangle(cornerRadius: 16 * scale)).frame(width: 150 * scale, height: 150 * scale)
                    }
                    .foregroundStyle(theme.text)
                    .padding(40 * scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .opacity(appear(t, at: ScoreShow.share))
                }
            }
        }
    }

    private func appear(_ t: Double, at start: Double) -> Double { ScoreShow.appear(t, at: start, over: 0.8) }

    @ViewBuilder private func left(_ t: Double) -> some View {
        VStack(spacing: 22 * scale) {
            HStack(spacing: 14 * scale) {
                ForEach(result.singers) { s in
                    HStack(spacing: 10 * scale) {
                        Circle().fill(s.color).frame(width: 18 * scale, height: 18 * scale)
                        Text(s.name)
                    }
                }
            }
            .font(.system(size: 32 * scale, weight: .bold))
            .reveal(appear(t, at: 0.2))
            if let clap = result.applause, settings.showApplause {
                HStack(spacing: 12 * scale) {
                    Text("👏")
                    Capsule().fill(.white.opacity(0.15)).frame(width: 260 * scale, height: 14 * scale)
                        .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 260 * scale * CGFloat(clap) / 100, height: 14 * scale) }
                    Text("\(clap)").monospacedDigit()
                }
                .font(.system(size: 30 * scale, weight: .bold))
                .animation(.spring(response: 0.6, dampingFraction: 0.7), value: clap)
            }
            ScoreMedallion(t: t, total: result.total, grade: result.total == nil ? nil : (result.grade ?? result.total.map(ScoreKeeper.grade)),
                           color: color, diameter: 460 * scale, label: (result.perSinger?.count ?? 0) > 1 ? String(localized: "Together") : nil)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ring = $0 }
            if let parts = result.perSinger, parts.count > 1 {
                HStack(spacing: 34 * scale) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                        let land = ScoreShow.pop(t, at: ScoreShow.stamp + 0.25 + Double(i) * 0.18)
                        VStack(spacing: 2 * scale) {
                            Text(ScoreKeeper.grade(p.count)).font(.system(size: 64 * scale, weight: .black, design: .rounded))
                            Text(p.name).font(.system(size: 24 * scale, weight: .semibold)).opacity(0.85)
                        }
                        .foregroundStyle(p.colorHex.map { Color(hex: $0) } ?? theme.text)
                        .scaleEffect(0.3 + 0.7 * land)
                        .opacity(min(1, land * 2))
                    }
                }
            }
            Text(HostWords.show(result.title)).font(.system(size: 60 * scale, weight: .black)).reveal(appear(t, at: ScoreShow.text))
            Text(HostWords.show(result.comment)).font(.system(size: 24 * scale)).opacity(0.8).multilineTextAlignment(.center).reveal(appear(t, at: ScoreShow.text + 0.3))
        }
    }

    @ViewBuilder private func right(_ t: Double) -> some View {
        VStack(alignment: .leading, spacing: 22 * scale) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20 * scale), count: 3), spacing: 20 * scale) {
                ForEach(Array(result.categories.enumerated()), id: \.offset) { i, c in
                    let a = appear(t, at: ScoreShow.details + Double(i) * 0.15)
                    VStack(alignment: .leading, spacing: 12 * scale) {
                        Text(HostWords.show(c.name).uppercased()).font(.system(size: 17 * scale, weight: .bold)).opacity(0.75)
                        Text("\(c.value)").font(.system(size: 64 * scale, weight: .black, design: .rounded))
                        GeometryReader { g in
                            Capsule().fill(.white.opacity(0.16)).overlay(alignment: .leading) {
                                Capsule().fill(.white).frame(width: g.size.width * CGFloat(c.value) / 100 * ScoreShow.easeOut(a))
                            }
                        }
                        .frame(height: 8 * scale)
                        Text(HostWords.show(c.note)).font(.system(size: 17 * scale)).opacity(0.7).lineLimit(2)
                    }
                    .padding(24 * scale)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30 * scale))
                    .reveal(a)
                }
            }
            if !result.badges.isEmpty {
                HStack(spacing: 14 * scale) {
                    ForEach(result.badges, id: \.self) { b in
                        Text(HostWords.show(b)).font(.system(size: 22 * scale, weight: .bold))
                            .padding(.horizontal, 24 * scale).padding(.vertical, 12 * scale)
                            .glassEffect(.regular.tint(color.opacity(0.4)), in: .capsule)
                    }
                }
                .reveal(appear(t, at: ScoreShow.badges))
            }
            if !result.leaderboard.isEmpty {
                HStack(spacing: 36 * scale) {
                    Text("TONIGHT").font(.system(size: 17 * scale, weight: .bold)).opacity(0.75)
                    ForEach(Array(result.leaderboard.prefix(4).enumerated()), id: \.offset) { i, r in
                        HStack(spacing: 10 * scale) {
                            Text("\(i + 1)").opacity(0.6).fontWeight(.heavy)
                            if let hex = r.colorHex { Circle().fill(Color(hex: hex)).frame(width: 14 * scale, height: 14 * scale) }
                            Text(r.name).fontWeight(i == 0 ? .heavy : .medium)
                            Text("\(r.count)").fontWeight(.heavy)
                        }
                    }
                }
                .font(.system(size: 24 * scale))
                .padding(24 * scale)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30 * scale))
                .reveal(appear(t, at: ScoreShow.board))
            }
        }
    }

}

private extension View {
    func reveal(_ a: Double) -> some View {
        opacity(a).offset(y: (1 - a) * 30).blur(radius: (1 - a) * 10)
    }
}

struct Confetti: View {
    var elapsed: Double
    var colors: [Color]
    var scale: CGFloat

    var body: some View {
        Canvas { ctx, size in
            for i in 0..<60 {
                let seed = Double(i) * 12.9898
                let x = (sin(seed) * 0.5 + 0.5) * size.width
                let speed = 140 + (sin(seed * 3.1) * 0.5 + 0.5) * 160
                let delay = (sin(seed * 7.7) * 0.5 + 0.5) * 3
                let t = elapsed - delay
                guard t > 0 else { continue }
                let y = (t * speed * Double(scale)).truncatingRemainder(dividingBy: Double(size.height) + 60) - 30
                let rot = t * (2 + sin(seed) * 2)
                var c = ctx
                c.translateBy(x: x + sin(t * 2 + seed) * 20, y: y)
                c.rotate(by: .radians(rot))
                c.fill(Path(roundedRect: CGRect(x: -6 * scale, y: -11 * scale, width: 12 * scale, height: 22 * scale), cornerRadius: 3), with: .color(colors[i % colors.count].opacity(0.85)))
            }
        }
        .allowsHitTesting(false)
    }
}
