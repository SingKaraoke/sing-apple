import SingCore
import SingDesign
import SwiftUI

extension PadModel {
    /// This tablet's own score when it sang through its own mic, or as one of the singers.
    func myScore(in r: PerformanceResult) -> SingerScore? {
        r.details?.first { $0.padID != nil && $0.padID == saved?.padID }
            ?? r.details?.first { $0.singerID != nil && $0.singerID == currentSingerID }
    }

    /// The result to play the full-screen show for, until someone closes it.
    var scoreShowResult: PerformanceResult? {
        guard state.settings.tv.immersiveReveal, state.nowPlaying.state == .finished, let r = state.result,
              r.entryID != dismissedScoreShow,
              Date.now.addingTimeInterval(clockOffset).timeIntervalSince(r.endedAt) < 90 else { return nil }
        return r
    }
}

/// The end-of-song show on the tablet, in step with the TV: same light, bursts and fireworks, with this tablet's own score.
struct PadScoreShow: View {
    @Environment(PadModel.self) private var model
    @Environment(\.singTheme) private var theme
    var result: PerformanceResult
    @State private var ring: CGRect = .zero
    @State private var area: CGRect = .zero

    var body: some View {
        let mine = model.myScore(in: result)
        let grade = mine?.grade ?? result.grade
        let colors = ScoreShow.palette(result, theme: theme)
        let tint = ScoreShow.color(hex: mine?.colorHex) ?? result.singers.first.flatMap { ScoreShow.color(hex: $0.colorHex) } ?? theme.accent
        TimelineView(.animation) { tl in
            let t = tl.date.addingTimeInterval(model.clockOffset).timeIntervalSince(result.endedAt)
            ZStack {
                BlobBackground(colors: colors, base: theme.background, period: 30, dim: 0.5)
                ScoreShowEffects(start: result.endedAt, clockOffset: model.clockOffset, key: result.entryID, tier: ScoreShow.tier(grade),
                                 colors: colors, confetti: model.state.settings.tv.showConfetti, scale: 0.7,
                                 focus: ScoreShow.focus(of: ring, in: area, fallback: UnitPoint(x: 0.28, y: 0.5)))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area = $0 }
                HStack(spacing: 48) {
                    hero(t, mine: mine, tint: tint)
                        .frame(maxWidth: .infinity)
                    details(t, mine: mine, tint: tint)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 48)
                .padding(.vertical, 32)
                .offset(ScoreShow.shake(t, scale: 0.6))
                if t >= ScoreShow.details {
                    Button { close() } label: { Image(systemName: "xmark").font(.title2.bold()).padding(14) }
                        .accessibilityLabel("Close")
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(28)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if t >= ScoreShow.details { close() } }
        }
        .foregroundStyle(.white)
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.5)) { model.dismissedScoreShow = result.entryID }
    }

    private func appear(_ t: Double, _ at: Double) -> Double { ScoreShow.appear(t, at: at) }

    @ViewBuilder private func hero(_ t: Double, mine: SingerScore?, tint: Color) -> some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text(result.songTitle).font(.title2.weight(.heavy)).lineLimit(1)
                Text(mine.map { "\($0.name)" } ?? result.singers.map(\.name).joined(separator: " & ")).font(.headline).opacity(0.75)
            }
            .rise(appear(t, 0.2))
            ScoreMedallion(t: t, total: mine?.total ?? result.total, grade: mine?.grade ?? result.grade, color: tint, diameter: 330,
                           label: mine != nil ? String(localized: "Your score") : nil)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ring = $0 }
            Text(HostWords.show(mine?.title ?? result.title)).font(.system(size: 38, weight: .black)).multilineTextAlignment(.center).rise(appear(t, ScoreShow.text))
            Text(HostWords.show(mine?.comment ?? result.comment)).font(.title3).opacity(0.85).multilineTextAlignment(.center).lineLimit(3).rise(appear(t, ScoreShow.text + 0.3))
        }
    }

    @ViewBuilder private func details(_ t: Double, mine: SingerScore?, tint: Color) -> some View {
        let categories = mine?.categories ?? result.categories
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(categories.enumerated()), id: \.offset) { i, c in
                let a = appear(t, ScoreShow.details + Double(i) * 0.15)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(LocalizedStringKey(c.name)).font(.headline)
                        Spacer()
                        Text("\(Int(Double(c.value) * ScoreShow.easeOut(a)))").font(.title2.weight(.black)).monospacedDigit()
                    }
                    GeometryReader { g in
                        Capsule().fill(.white.opacity(0.14)).overlay(alignment: .leading) {
                            Capsule().fill(LinearGradient(colors: [tint, .white], startPoint: .leading, endPoint: .trailing))
                                .frame(width: g.size.width * CGFloat(c.value) / 100 * ScoreShow.easeOut(a))
                                .shadow(color: tint, radius: 8)
                        }
                    }
                    .frame(height: 10)
                    if !c.note.isEmpty { Text(HostWords.show(c.note)).font(.subheadline).opacity(0.7) }
                }
                .rise(a)
            }
            let others = (result.details ?? []).filter { $0.id != mine?.id }
            if mine != nil, !others.isEmpty || result.total != nil {
                HStack(spacing: 22) {
                    if let total = result.total, (result.details?.count ?? 0) > 1 {
                        VStack(spacing: 0) {
                            Text("\(total)").font(.system(size: 36, weight: .black, design: .rounded))
                            Text("Together").font(.caption.weight(.bold)).opacity(0.75)
                        }
                    }
                    ForEach(others) { o in
                        VStack(spacing: 0) {
                            Text(o.grade).font(.system(size: 36, weight: .black, design: .rounded))
                            Text(o.name).font(.caption.weight(.bold)).opacity(0.85)
                        }
                        .foregroundStyle(ScoreShow.color(hex: o.colorHex) ?? .white)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
                .rise(appear(t, ScoreShow.badges))
            }
            if !result.badges.isEmpty || result.applause != nil {
                HStack(spacing: 10) {
                    ForEach(result.badges, id: \.self) { b in
                        Text(HostWords.show(b)).font(.subheadline.weight(.bold)).padding(.horizontal, 16).padding(.vertical, 8)
                            .glassEffect(.regular.tint(tint.opacity(0.4)), in: .capsule)
                    }
                    if let clap = result.applause {
                        Text("👏 \(clap)").font(.subheadline.weight(.bold)).padding(.horizontal, 16).padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                    }
                }
                .rise(appear(t, ScoreShow.board))
            }
        }
    }
}

private extension View {
    func rise(_ a: Double) -> some View {
        opacity(a).offset(y: (1 - a) * 24).blur(radius: (1 - a) * 8)
    }
}
