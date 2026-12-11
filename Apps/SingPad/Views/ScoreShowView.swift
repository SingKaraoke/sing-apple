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
            Text(mine?.title ?? result.title).font(.system(size: 38, weight: .black)).multilineTextAlignment(.center).rise(appear(t, ScoreShow.text))
            Text(mine?.comment ?? result.comment).font(.title3).opacity(0.85).multilineTextAlignment(.center).lineLimit(3).rise(appear(t, ScoreShow.text + 0.3))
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
                    if !c.note.isEmpty { Text(c.note).font(.subheadline).opacity(0.7) }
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
                        Text(b).font(.subheadline.weight(.bold)).padding(.horizontal, 16).padding(.vertical, 8)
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

/// The quiz's win and game-over bursts across the whole tablet, in step with the TV.
struct QuizCelebration: View {
    @Environment(PadModel.self) private var model
    var q: QuizState
    @State private var dismissed: String?

    private struct Show {
        var key: String
        var start: Date
        var tier: ScoreShow.Tier
        var colors: [Color]
        var title: String
        var subtitle: String?
        var points: Int?
        var length: Double
        var confetti: Bool
    }

    var body: some View {
        if let s = show, s.key != dismissed {
            let over = Date.now.addingTimeInterval(model.clockOffset).timeIntervalSince(q.phaseStartedAt) > s.length
            TimelineView(.animation(minimumInterval: nil, paused: over)) { tl in
                let age = tl.date.addingTimeInterval(model.clockOffset).timeIntervalSince(q.phaseStartedAt)
                let fade = min(ScoreShow.appear(age, at: 0, over: 0.35), 1 - ScoreShow.appear(age, at: s.length - 0.6, over: 0.6))
                if age < s.length {
                    ZStack {
                        RadialGradient(colors: [QuizLook.base.opacity(0.55), QuizLook.base.opacity(0.92)], center: .center, startRadius: 40, endRadius: 900)
                        ScoreShowEffects(start: s.start, clockOffset: model.clockOffset, key: s.key, tier: s.tier,
                                         colors: s.colors, confetti: s.confetti, scale: 0.75, focus: UnitPoint(x: 0.5, y: 0.42))
                        VStack(spacing: 18) {
                            Text(s.title)
                                .font(.system(size: 92, weight: .black, design: .rounded))
                                .foregroundStyle(LinearGradient(colors: [.white, QuizLook.gold, QuizLook.amber], startPoint: .top, endPoint: .bottom))
                                .shadow(color: QuizLook.gold.opacity(0.6), radius: 30)
                                .multilineTextAlignment(.center)
                                .scaleEffect(0.6 + 0.4 * ScoreShow.pop(age, at: 0.1))
                            if let sub = s.subtitle {
                                Text(sub)
                                    .font(.system(size: 40, weight: .bold, design: .rounded))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .opacity(ScoreShow.appear(age, at: 0.5))
                            }
                            if let p = s.points, p != 0 {
                                Text(p > 0 ? "+\(p)" : "\(p)")
                                    .font(.system(size: 64, weight: .black, design: .rounded).monospacedDigit())
                                    .foregroundStyle(p > 0 ? QuizLook.gold : QuizLook.wrong)
                                    .padding(.horizontal, 30).padding(.vertical, 8)
                                    .glassEffect(.regular.tint(QuizLook.gold.opacity(0.15)), in: .capsule)
                                    .scaleEffect(0.5 + 0.5 * ScoreShow.pop(age, at: ScoreShow.burst))
                                    .opacity(ScoreShow.appear(age, at: ScoreShow.burst, over: 0.2))
                            }
                        }
                        .padding(48)
                    }
                    .opacity(fade)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.4)) { dismissed = s.key } }
                }
            }
            .foregroundStyle(.white)
            .ignoresSafeArea()
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .transition(.opacity)
        }
    }

    private var show: Show? {
        let gold = [QuizLook.gold, QuizLook.amber]
        switch q.phase {
        case .outcome:
            let ids = q.format == .ensemble ? q.players.map(\.id) : q.currentPlayerIDs
            let winners = ids.filter { v in q.verdicts?[v].map { !$0.isEmpty && $0.allSatisfy { $0 } } ?? false }
            guard !winners.isEmpty else { return nil }
            let mine = model.myQuizPlayers(q)
            let me = winners.first { mine.contains($0) }
            let names = winners.compactMap { q.player($0)?.name }
            return Show(key: "\(q.gameID)-\(q.round)", start: q.phaseStartedAt, tier: q.inFinale ? .legend : .bright,
                        colors: winners.compactMap { q.player($0) }.map { QuizLook.color($0.colorHex) } + gold,
                        title: q.format == .ensemble ? "Bravo !" : "C'est la suite !",
                        subtitle: q.expectedWords?.joined(separator: " ") ?? names.joined(separator: " & "),
                        points: q.practice ? nil : me.flatMap { q.roundPoints?[$0] }, length: 6, confetti: false)
        case .gameOver:
            guard !q.practice else { return nil }
            let winners = (q.winnerIDs ?? []).compactMap { q.player($0) }
            let top = q.players.map { q.scores[$0.id] ?? 0 }.max() ?? 0
            let leaders = q.players.filter { (q.scores[$0.id] ?? 0) == top }
            guard let lead = winners.first ?? (top > 0 && leaders.count == 1 ? leaders.first : nil), (q.scores[lead.id] ?? 0) > 0 else { return nil }
            return Show(key: q.gameID, start: q.phaseStartedAt.addingTimeInterval(1.3), tier: q.title != nil ? .legend : .fireworks,
                        colors: winners.map { QuizLook.color($0.colorHex) } + gold,
                        title: winners.count > 1 ? winners.map(\.name).joined(separator: " & ") : "Bravo \(lead.name) !",
                        subtitle: q.title ?? "\(q.scores[lead.id] ?? 0) points", points: nil, length: 7.5, confetti: true)
        default:
            return nil
        }
    }
}
