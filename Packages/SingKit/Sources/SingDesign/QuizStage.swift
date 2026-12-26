import SingCore
import SwiftUI

/// The look of "La Suite !": a warm stage at night, aubergine and ink with amber light.
public enum QuizLook {
    public static let base = Color(hex: "#120914")
    public static let blobs = ["#3A1440", "#24102F", "#5C1E3E", "#B9772A", "#2B0F24"].map(Color.init(hex:))
    public static let gold = Color(hex: "#FFC145")
    public static let amber = Color(hex: "#F2A541")
    public static let right = Color(hex: "#7BE07B")
    public static let wrong = Color(hex: "#FF7A45")

    public static func color(_ hex: String?) -> Color { hex.map(Color.init(hex:)) ?? amber }
}

/// The "La Suite !" wordmark, the "!" glowing. `build` runs 0…1 while it lights up.
public struct QuizWordmark: View {
    var size: CGFloat
    var build: Double

    public init(size: CGFloat, build: Double = 1) {
        self.size = size
        self.build = build
    }

    public var body: some View {
        let b = max(0, min(1, build))
        HStack(alignment: .firstTextBaseline, spacing: size * 0.12) {
            Text("La Suite")
                .foregroundStyle(LinearGradient(colors: [.white, Color(hex: "#FFE3B0")], startPoint: .top, endPoint: .bottom))
                .overlay {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.35)
                            .offset(x: g.size.width * (1.4 * b - 0.4))
                            .blendMode(.plusLighter)
                            .opacity(b < 1 ? 1 : 0)
                    }
                    .mask(Text("La Suite").font(.system(size: size, weight: .black, design: .rounded)))
                }
            Text("!")
                .foregroundStyle(QuizLook.gold)
                .shadow(color: QuizLook.gold.opacity(0.9 * b), radius: size * 0.18)
                .shadow(color: QuizLook.amber.opacity(0.6 * b), radius: size * 0.4)
                .scaleEffect(0.6 + 0.4 * ScoreShow.pop(b * 1.6, at: 0.6))
                .opacity(b > 0.55 ? 1 : 0)
        }
        .font(.system(size: size, weight: .black, design: .rounded))
        .opacity(min(1, b * 2.5))
        .blur(radius: (1 - min(1, b * 2)) * size * 0.12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(say("La Suite !"))
    }
}

/// Aubergine blobs, slow spotlight beams and a soft floor reflection.
public struct QuizBackdrop: View {
    var dim: Double
    var spotlights: Bool
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.offscreenRender) private var offscreen

    public init(dim: Double = 0, spotlights: Bool = true, still: Bool = false) {
        self.dim = dim
        self.spotlights = spotlights
        self.still = still
    }

    public var body: some View {
        ZStack {
            BlobBackground(colors: QuizLook.blobs, base: QuizLook.base, period: 46, dim: 0.35, still: still)
            if spotlights, !offscreen { SpotlightLayers(still: still || reduceMotion) }
            LinearGradient(colors: [.clear, QuizLook.amber.opacity(0.10)], startPoint: .center, endPoint: .bottom)
            Color.black.opacity(dim)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Lays children in rows, wrapping when a row is full, each row centred. Slots never get cut.
public struct FlowRow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    var leading: Bool

    public init(spacing: CGFloat, lineSpacing: CGFloat, leading: Bool = false) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
        self.leading = leading
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width + 1 {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((i, s))
            x += s.width + spacing
        }
        return rows
    }

    private func rowWidth(_ row: [(Int, CGSize)]) -> CGFloat {
        let words: CGFloat = row.map(\.1.width).reduce(0, +)
        return words + spacing * CGFloat(max(0, row.count - 1))
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let r = rows(subviews, width: width)
        let heights: [CGFloat] = r.map { row in row.map(\.1.height).max() ?? 0 }
        let h: CGFloat = heights.reduce(0, +) + lineSpacing * CGFloat(max(0, r.count - 1))
        let w: CGFloat = r.map { rowWidth($0) }.max() ?? 0
        return CGSize(width: min(width, w), height: h)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: max(bounds.width, proposal.width ?? 0)) {
            let rowHeight: CGFloat = row.map(\.1.height).max() ?? 0
            var x: CGFloat = leading ? bounds.minX : bounds.midX - rowWidth(row) / 2
            for (i, s) in row {
                subviews[i].place(at: CGPoint(x: x, y: y + (rowHeight - s.height) / 2), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += rowHeight + lineSpacing
        }
    }
}

// MARK: Mode picker

/// Shown on the TV until somebody picks a mode on a tablet or on the Mac.
struct ModePickerStage: View {
    var model: TVStageModel
    var scale: CGFloat
    @Environment(\.singTheme) private var theme

    var body: some View {
        VStack(spacing: 60 * scale) {
            Text(say("Ce soir, on joue à quoi ?"))
                .font(.system(size: 54 * scale, weight: .bold, design: .rounded))
            HStack(spacing: 40 * scale) {
                panel(symbol: "music.mic", title: Text(say("Karaoké")), subtitle: say("Toute la bibliothèque, paroles synchronisées"), tint: theme.accent)
                panel(symbol: "text.word.spacing", title: Text("La Suite \(Text("!").foregroundStyle(QuizLook.gold))"), subtitle: say("Chantez la suite : le quiz des paroles"), tint: QuizLook.gold)
                panel(symbol: "theatermasks.fill", title: Text(say("Le Grand Show")), subtitle: say("Relais, battle, blind test : la soirée en équipes"), tint: ShowLook.green)
            }
            HStack(spacing: 30 * scale) {
                if model.settings.showJoinQR {
                    QRCodeView(model.joinURL)
                        .padding(12 * scale)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16 * scale))
                        .frame(width: 150 * scale, height: 150 * scale)
                }
                VStack(alignment: .leading, spacing: 8 * scale) {
                    Text(say("Choisissez sur une tablette ou sur le Mac")).font(.system(size: 30 * scale, weight: .semibold))
                    if model.settings.showJoinQR {
                        Text(say("Code invité \(model.guestCode)")).font(.system(size: 24 * scale, weight: .medium, design: .monospaced)).opacity(0.7)
                    }
                }
            }
            .padding(24 * scale)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32 * scale))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func panel(symbol: String, title: Text, subtitle: String, tint: Color) -> some View {
        VStack(spacing: 26 * scale) {
            Image(systemName: symbol)
                .font(.system(size: 110 * scale, weight: .semibold))
                .foregroundStyle(tint)
                .shadow(color: tint.opacity(0.6), radius: 30 * scale)
            title.font(.system(size: 64 * scale, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 24 * scale)
            Text(subtitle).font(.system(size: 28 * scale, weight: .medium)).opacity(0.75).multilineTextAlignment(.center)
        }
        .frame(width: 510 * scale, height: 480 * scale)
        .glassEffect(.regular.tint(tint.opacity(0.12)), in: RoundedRectangle(cornerRadius: 56 * scale))
    }
}

// MARK: Quiz stage

/// The TV in quiz mode. Every timed effect is a function of the Mac's clock, so all screens play in step.
struct QuizStage: View {
    var model: TVStageModel
    var scale: CGFloat

    private var settings: QuizSettings { model.quizSettings }

    var body: some View {
        let q = model.quiz
        SettlingTimeline(until: busyUntil(q), rest: q?.timerEndsAt != nil ? 0.1 : 0.25) { date in
            let now = date.addingTimeInterval(model.clockOffset)
            ZStack {
                QuizBackdrop(dim: dim(q, now: now), spotlights: settings.spotlights)
                    .padding(.horizontal, -140 * scale)
                    .padding(.vertical, -80 * scale)
                Group {
                    if let q, !q.suspended, q.phase != .suspended {
                        screen(q, now: now)
                            .id(screenKey(q))
                            .transition(.blurFade)
                    } else {
                        QuizLobby(model: model, scale: scale, suspended: q != nil || model.quizResumable)
                            .transition(.blurFade)
                    }
                }
                .animation(.easeInOut(duration: 0.7), value: q.map(screenKey))
                if let q, let e = q.event, now.timeIntervalSince(e.at) < 4 {
                    eventToast(e, in: q, age: now.timeIntervalSince(e.at))
                }
                if q?.paused == true {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 90 * scale, weight: .bold))
                        .padding(50 * scale)
                        .glassEffect(.regular, in: .circle)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
    }

    /// How long the current screen has something moving with the clock; afterwards it only ticks for the timer.
    private func busyUntil(_ q: QuizState?) -> Date {
        guard let q else { return .distantPast }
        let length: Double = switch q.phase {
        case .intro: 8
        case .songReveal, .songChoice, .roundIntro: 3
        case .suspense: 4
        case .reveal: 1
        case .outcome, .gameOver: 60
        default: 0
        }
        let end = max(q.phaseStartedAt.addingTimeInterval(length), q.event.map { $0.at.addingTimeInterval(4) } ?? .distantPast)
        return end.addingTimeInterval(-model.clockOffset)
    }

    private func dim(_ q: QuizState?, now: Date) -> Double {
        guard let q else { return 0 }
        switch q.phase {
        case .suspense: return min(0.45, now.timeIntervalSince(q.phaseStartedAt) * 0.3)
        case .reveal: return 0.4
        case .locked: return 0.15
        default: return 0
        }
    }

    /// Phases sharing a screen keep one key so the slots stay put while their state changes.
    private func screenKey(_ q: QuizState) -> String {
        switch q.phase {
        case .playing, .approach: "lyrics\(q.round)"
        case .stopped, .answering, .locked, .suspense, .reveal: "blank\(q.round)"
        case .playOut: "out\(q.round)"
        default: "\(q.phase.rawValue)\(q.round)"
        }
    }

    @ViewBuilder private func screen(_ q: QuizState, now: Date) -> some View {
        let age = now.timeIntervalSince(q.phaseStartedAt)
        switch q.phase {
        case .intro:
            QuizTitleCard(age: age, scale: scale)
        case .board:
            QuizBoard(q: q, now: now, scale: scale)
        case .songChoice:
            QuizSongChoice(q: q, age: age, scale: scale)
        case .roundIntro:
            QuizRoundIntro(q: q, age: age, scale: scale)
        case .duelNext:
            QuizDuelNext(q: q, scale: scale)
        case .songReveal:
            QuizSongReveal(q: q, artwork: model.artwork, age: age, scale: scale)
        case .playing, .approach, .playOut:
            QuizLyrics(q: q, model: model, now: now, scale: scale)
        case .stopped, .answering, .locked, .suspense, .reveal:
            QuizBlankStage(q: q, settings: settings, now: now, scale: scale)
        case .outcome:
            QuizOutcome(q: q, now: now, clockOffset: model.clockOffset, scale: scale)
        case .finaleOffer:
            QuizFinaleOffer(q: q, scale: scale)
        case .gameOver:
            QuizGameOver(q: q, age: age, clockOffset: model.clockOffset, scale: scale)
        case .suspended:
            QuizLobby(model: model, scale: scale, suspended: true)
        }
    }

    private func eventToast(_ e: QuizEvent, in q: QuizState, age: Double) -> some View {
        let color = q.player(e.playerID ?? "").map { QuizLook.color($0.colorHex) } ?? QuizLook.gold
        let symbol = switch e.kind {
        case "joker": "sparkles"
        case "referee": "flag.fill"
        case "bell": "bell.and.waves.left.and.right.fill"
        default: "bell.fill"
        }
        return HStack(spacing: 14 * scale) {
            Image(systemName: symbol).foregroundStyle(color).symbolEffect(.bounce, value: e.at)
            Text(say(e.text))
        }
        .font(.system(size: 30 * scale, weight: .bold, design: .rounded))
        .padding(.horizontal, 28 * scale).padding(.vertical, 14 * scale)
        .glassEffect(.regular.tint(color.opacity(0.18)), in: .capsule)
        .scaleEffect(0.7 + 0.3 * ScoreShow.pop(age, at: 0))
        .opacity(age > 3.4 ? max(0, (4 - age) / 0.6) : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 10 * scale)
    }
}

/// Mode chosen but no game yet, or a game set aside.
struct QuizLobby: View {
    var model: TVStageModel
    var scale: CGFloat
    var suspended: Bool
    @State private var shown = Date.now

    var body: some View {
        SettlingTimeline(until: shown.addingTimeInterval(3.2), rest: 60) { date in
            let age = date.timeIntervalSince(shown)
            HStack(alignment: .center, spacing: 90 * scale) {
                VStack(alignment: .leading, spacing: 28 * scale) {
                    QuizWordmark(size: 150 * scale, build: min(1, age / 2.2))
                    Text(say("Chantez la suite"))
                        .font(.system(size: 44 * scale, weight: .semibold, design: .rounded))
                        .opacity(ScoreShow.appear(age, at: 1.6))
                    Text(suspended ? say("Une partie est en pause : reprenez-la depuis une tablette.") : say("Lancez une partie depuis une tablette."))
                        .font(.system(size: 32 * scale, weight: .medium))
                        .opacity(0.75 * ScoreShow.appear(age, at: 2.0))
                }
                Spacer()
                if model.settings.showJoinQR {
                    VStack(spacing: 20 * scale) {
                        QRCodeView(model.joinURL)
                            .padding(24 * scale)
                            .background(.white, in: RoundedRectangle(cornerRadius: 28 * scale))
                            .frame(width: 320 * scale, height: 320 * scale)
                        Text(say("Scannez pour jouer")).font(.system(size: 30 * scale, weight: .bold))
                        Text(say("Code invité \(model.guestCode)")).font(.system(size: 24 * scale, weight: .medium, design: .monospaced)).opacity(0.75)
                    }
                    .padding(36 * scale)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 44 * scale))
                    .opacity(ScoreShow.appear(age, at: 1.0))
                }
            }
        }
    }
}

struct QuizTitleCard: View {
    var age: Double
    var scale: CGFloat

    var body: some View {
        VStack(spacing: 30 * scale) {
            QuizWordmark(size: 220 * scale, build: min(1, age / 2.6))
                .scaleEffect(1 + 0.03 * min(1, age / 7))
            Text(say("Chantez la suite"))
                .font(.system(size: 48 * scale, weight: .semibold, design: .rounded))
                .tracking(6 * scale)
                .opacity(ScoreShow.appear(age, at: 2.4, over: 1))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Shared pieces

/// Player name and score, small, in their colour.
struct QuizPlayerPill: View {
    var player: QuizPlayer
    var score: Int?
    var active: Bool
    var scale: CGFloat

    var body: some View {
        let c = QuizLook.color(player.colorHex)
        HStack(spacing: 12 * scale) {
            Circle().fill(c).frame(width: 18 * scale, height: 18 * scale)
                .shadow(color: c.opacity(active ? 0.9 : 0), radius: 10 * scale)
            if let e = player.emoji { Text(e) }
            Text(player.name).fontWeight(.bold)
            if let score { Text("\(score)").monospacedDigit().opacity(0.85).contentTransition(.numericText()) }
        }
        .font(.system(size: 28 * scale, weight: .semibold, design: .rounded))
        .padding(.horizontal, 22 * scale).padding(.vertical, 12 * scale)
        .glassEffect(.regular.tint(c.opacity(active ? 0.28 : 0.08)), in: .capsule)
        .scaleEffect(active ? 1.06 : 1)
        .opacity(active ? 1 : 0.8)
    }
}

/// The finale amount, shown as points on the cagnotte.
struct QuizCagnotteChip: View {
    var amount: Int
    var scale: CGFloat

    var body: some View {
        HStack(spacing: 10 * scale) {
            Image(systemName: "star.circle.fill").foregroundStyle(QuizLook.gold)
            Text(say("Cagnotte")).opacity(0.8)
            Text(amount.formatted(.number.locale(Locale(identifier: "fr_FR")))).monospacedDigit().foregroundStyle(QuizLook.gold).contentTransition(.numericText())
            Text("pts").opacity(0.7)
        }
        .font(.system(size: 28 * scale, weight: .heavy, design: .rounded))
        .padding(.horizontal, 22 * scale).padding(.vertical, 12 * scale)
        .glassEffect(.regular.tint(QuizLook.gold.opacity(0.15)), in: .capsule)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: amount)
    }
}

/// One pill per player; the match shows the holder (crown) against the challenger.
struct QuizScoreboard: View {
    var q: QuizState
    var scale: CGFloat

    var body: some View {
        let showScores = !q.practice
        HStack(spacing: 18 * scale) {
            if q.format == .match, q.stage == .finale, let id = q.currentPlayerIDs.first, let p = q.player(id) {
                QuizPlayerPill(player: p, score: nil, active: true, scale: scale)
                QuizCagnotteChip(amount: q.finaleSecured ?? 0, scale: scale)
            } else if q.format == .duel, q.players.count == 2 {
                QuizPlayerPill(player: q.players[0], score: q.scores[q.players[0].id], active: q.currentPlayerIDs.contains(q.players[0].id), scale: scale)
                Text("vs").font(.system(size: 26 * scale, weight: .heavy, design: .rounded)).opacity(0.6)
                QuizPlayerPill(player: q.players[1], score: q.scores[q.players[1].id], active: q.currentPlayerIDs.contains(q.players[1].id), scale: scale)
                if let c = q.champion, c.streak > 0 {
                    Label("\(c.streak)", systemImage: "crown.fill")
                        .font(.system(size: 24 * scale, weight: .bold, design: .rounded))
                        .foregroundStyle(QuizLook.gold)
                        .padding(.horizontal, 16 * scale).padding(.vertical, 8 * scale)
                        .glassEffect(.regular, in: .capsule)
                }
            } else if q.format == .match, q.players.count == 2 {
                let mp = q.matchPlayers
                ForEach(Array(mp.enumerated()), id: \.element.id) { i, p in
                    if i == 1 { Text("vs").font(.system(size: 26 * scale, weight: .heavy, design: .rounded)).opacity(0.6) }
                    HStack(spacing: 8 * scale) {
                        if p.id == q.holderID { Image(systemName: "crown.fill").foregroundStyle(QuizLook.gold).font(.system(size: 24 * scale, weight: .bold)) }
                        QuizPlayerPill(player: p, score: q.scores[p.id] ?? 0, active: q.currentPlayerIDs.contains(p.id), scale: scale)
                            .overlay(alignment: .bottom) {
                                if q.isIsolated(p.id) {
                                    Label(say("isolé"), systemImage: "headphones")
                                        .font(.system(size: 18 * scale, weight: .bold, design: .rounded))
                                        .padding(.horizontal, 10 * scale).padding(.vertical, 4 * scale)
                                        .glassEffect(.regular, in: .capsule)
                                        .offset(y: 26 * scale)
                                }
                            }
                    }
                }
            } else {
                ForEach(q.players) { p in
                    QuizPlayerPill(player: p, score: showScores ? q.scores[p.id] : nil, active: q.currentPlayerIDs.contains(p.id) && q.format != .ensemble, scale: scale)
                }
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: q.scores)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: q.currentPlayerIDs)
    }
}

struct QuizLevelChip: View {
    var q: QuizState
    var scale: CGFloat

    var body: some View {
        HStack(spacing: 10 * scale) {
            if q.format == .match, q.stage == .finale {
                Image(systemName: "flame.fill").foregroundStyle(QuizLook.gold)
                if (q.finaleStep ?? 0) >= (q.finaleValues?.count ?? 5) {
                    Text(say("Quitte ou double"))
                } else {
                    Text(say("Palier \((q.finaleStep ?? 0) + 1)"))
                    Text("\((q.finaleStake ?? 0).formatted(.number.locale(Locale(identifier: "fr_FR"))))").foregroundStyle(QuizLook.gold).monospacedDigit()
                }
            } else if q.format == .parcours, q.inFinale {
                Image(systemName: "flame.fill").foregroundStyle(QuizLook.gold)
                Text(say("Quitte ou double"))
            } else if q.format == .duel {
                Text(say("\(q.duelWords ?? q.blank?.wordCount ?? 0) mots"))
            } else if q.format == .match, q.stage == .common {
                Image(systemName: "music.note.list").foregroundStyle(QuizLook.gold)
                Text(say("Chanson commune"))
                Text(say("· ligne \((q.segment ?? 0) + 1)")).opacity(0.7).monospacedDigit()
            } else if !q.practice, let l = q.currentLevel {
                Text("\(l)").foregroundStyle(QuizLook.gold).monospacedDigit()
                Text("points").opacity(0.8)
            } else {
                Text(say("Entraînement"))
            }
        }
        .font(.system(size: 26 * scale, weight: .bold, design: .rounded))
        .padding(.horizontal, 22 * scale).padding(.vertical, 10 * scale)
        .glassEffect(.regular, in: .capsule)
    }
}

/// The parcours levels, highest on top, with a tick or a cross once played.
struct QuizLadder: View {
    var q: QuizState
    var scale: CGFloat

    var body: some View {
        VStack(spacing: 14 * scale) {
            ForEach(Array(q.ladder.enumerated()).reversed(), id: \.offset) { i, r in
                let current = i == q.levelIndex
                HStack(spacing: 14 * scale) {
                    Text("\(r.level)").monospacedDigit().frame(width: 70 * scale, alignment: .trailing)
                    ZStack {
                        if let right = r.right {
                            Image(systemName: right ? "checkmark" : "xmark").foregroundStyle(right ? QuizLook.right : QuizLook.wrong)
                        } else {
                            Circle().fill(.white.opacity(current ? 0.9 : 0.25)).frame(width: 12 * scale, height: 12 * scale)
                        }
                    }
                    .frame(width: 36 * scale)
                }
                .font(.system(size: 30 * scale, weight: .heavy, design: .rounded))
                .foregroundStyle(current ? QuizLook.gold : .white)
                .opacity(r.right == nil && !current ? 0.55 : 1)
                .padding(.horizontal, 20 * scale).padding(.vertical, 10 * scale)
                .glassEffect(current ? .regular.tint(QuizLook.gold.opacity(0.2)) : .identity, in: .capsule)
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: q.levelIndex)
    }
}

/// The finale's steps, highest on top: secured ones lit, the one in play outlined.
struct QuizFinaleLadder: View {
    var q: QuizState
    var scale: CGFloat

    var body: some View {
        let values = q.finaleValues ?? []
        let step = q.finaleStep ?? 0
        let secured = q.finaleSecured ?? 0
        VStack(spacing: 14 * scale) {
            ForEach(Array(values.enumerated()).reversed(), id: \.offset) { i, v in
                let current = i == step
                let done = secured >= v
                HStack(spacing: 14 * scale) {
                    Text(v.formatted(.number.locale(Locale(identifier: "fr_FR")))).monospacedDigit().frame(width: 150 * scale, alignment: .trailing)
                    Image(systemName: done ? "checkmark" : "circle.fill")
                        .font(.system(size: done ? 26 * scale : 12 * scale, weight: .heavy))
                        .foregroundStyle(done ? QuizLook.right : .white.opacity(current ? 0.9 : 0.25))
                        .frame(width: 36 * scale)
                }
                .font(.system(size: 30 * scale, weight: .heavy, design: .rounded))
                .foregroundStyle(current ? QuizLook.gold : .white)
                .opacity(done || current ? 1 : 0.55)
                .padding(.horizontal, 20 * scale).padding(.vertical, 10 * scale)
                .glassEffect(current ? .regular.tint(QuizLook.gold.opacity(0.2)) : .identity, in: .capsule)
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: step)
    }
}

// MARK: Board

struct QuizBoard: View {
    var q: QuizState
    var now: Date
    var scale: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: 60 * scale) {
            VStack(alignment: .leading, spacing: 40 * scale) {
                QuizScoreboard(q: q, scale: scale)
                Spacer(minLength: 0)
                Text(boardTitle)
                    .font(.system(size: 40 * scale, weight: .semibold, design: .rounded))
                    .opacity(0.8)
                    .frame(maxWidth: .infinity)
                let many = q.themes.count > 3
                HStack(spacing: (many ? 30 : 60) * scale) {
                    ForEach(Array(q.themes.enumerated()), id: \.element.id) { i, theme in
                        card(theme, index: i, compact: many)
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            if !q.practice, q.format == .parcours {
                QuizLadder(q: q, scale: scale)
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.75), value: q.chosenThemeID)
    }

    private var boardTitle: String {
        let name = q.currentPlayerIDs.first.flatMap(q.player)?.name
        if q.chosenThemeID != nil { return say("Thème choisi") }
        if q.format == .match, let name { return say("\(name) choisit un thème") }
        return say("Choisissez un thème")
    }

    private func card(_ theme: QuizTheme, index: Int, compact: Bool) -> some View {
        let chosen = q.chosenThemeID == theme.id
        let other = q.chosenThemeID != nil && !chosen
        return VStack(spacing: 24 * scale) {
            if let pts = theme.points {
                Text("\(pts)")
                    .font(.system(size: (compact ? 64 : 80) * scale, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(QuizLook.gold)
                    .shadow(color: QuizLook.amber.opacity(0.7), radius: 20 * scale)
            }
            Image(systemName: theme.symbol)
                .font(.system(size: (theme.points != nil ? 48 : 96) * scale, weight: .semibold))
                .foregroundStyle(QuizLook.gold)
                .shadow(color: QuizLook.amber.opacity(0.7), radius: 24 * scale)
            Text(say(theme.name))
                .font(.system(size: (compact ? 36 : 54) * scale, weight: .black, design: .rounded))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            if let pts = theme.points, let w = QuizEngine.themeWords[pts] {
                Text(w.lowerBound == w.upperBound ? say("\(w.lowerBound) mots") : say("\(w.lowerBound) à \(w.upperBound) mots"))
                    .font(.system(size: 24 * scale, weight: .bold, design: .rounded)).opacity(0.7)
            }
            if theme.points == nil, let l = q.currentLevel, !q.practice, q.format == .parcours {
                Text(say("\(l) points")).font(.system(size: 30 * scale, weight: .bold, design: .rounded)).foregroundStyle(QuizLook.gold).opacity(0.9)
            }
        }
        .padding((compact ? 24 : 40) * scale)
        .frame(width: (compact ? 300 : 520) * scale, height: (compact ? 400 : 440) * scale)
        .glassEffect(.regular.tint((chosen ? QuizLook.gold : QuizLook.amber).opacity(chosen ? 0.25 : 0.06)), in: RoundedRectangle(cornerRadius: 52 * scale))
        .overlay {
            if chosen { RoundedRectangle(cornerRadius: 52 * scale).strokeBorder(QuizLook.gold, lineWidth: 4 * scale).shadow(color: QuizLook.gold, radius: 16 * scale) }
        }
        .modifier(Bobbing(on: !chosen, phase: Double(index) * 1.7, height: 10 * scale))
        .scaleEffect(chosen ? 1.08 : (other ? 0.9 : 1))
        .opacity(other ? 0.3 : 1)
        .blur(radius: other ? 4 * scale : 0)
    }
}

/// A slow float that moves only the finished picture of the card.
struct Bobbing: ViewModifier {
    var on: Bool
    var phase: Double
    var height: CGFloat

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: 0.0, repeating: on) { view, v in
                view.offset(y: sin(v + phase) * height)
            } keyframes: { _ in
                LinearKeyframe(2 * .pi, duration: 7)
            }
    }
}

struct QuizSongReveal: View {
    var q: QuizState
    var artwork: Image?
    var age: Double
    var scale: CGFloat

    var body: some View {
        VStack(spacing: 34 * scale) {
            if let name = q.themes.first(where: { $0.id == q.chosenThemeID })?.name {
                Text(name.uppercased())
                    .font(.system(size: 26 * scale, weight: .bold, design: .rounded))
                    .tracking(5 * scale)
                    .foregroundStyle(QuizLook.gold)
                    .opacity(ScoreShow.appear(age, at: 0))
            }
            if let art = artwork {
                art.resizable().scaledToFill()
                    .frame(width: 320 * scale, height: 320 * scale)
                    .clipShape(RoundedRectangle(cornerRadius: 36 * scale))
                    .shadow(color: .black.opacity(0.5), radius: 40 * scale, y: 20 * scale)
                    .scaleEffect(0.85 + 0.15 * ScoreShow.pop(age, at: 0.2))
                    .opacity(ScoreShow.appear(age, at: 0.2, over: 0.4))
            }
            if let s = q.song {
                Text(s.title)
                    .font(.system(size: 92 * scale, weight: .black, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.5)
                    .opacity(ScoreShow.appear(age, at: 0.5))
                    .offset(y: 30 * scale * (1 - ScoreShow.easeOut(ScoreShow.appear(age, at: 0.5))))
                Text(s.year.map { "\(s.artist) · \($0)" } ?? s.artist)
                    .font(.system(size: 42 * scale, weight: .semibold))
                    .opacity(0.75 * ScoreShow.appear(age, at: 0.9))
            }
            QuizLevelChip(q: q, scale: scale).opacity(ScoreShow.appear(age, at: 1.3))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Lyrics

/// The karaoke view with the quiz's lines: the lines before the blank, then the slots as the next line.
struct QuizLyrics: View {
    var q: QuizState
    var model: TVStageModel
    var now: Date
    var scale: CGFloat

    var body: some View {
        let offset = model.clockOffset
        let time = { q.clock?.position(at: .now.addingTimeInterval(offset)) ?? 0 }
        let lines = q.lines ?? []
        let approach = q.phase == .approach
        var tv = model.settings
        if approach { tv.showNextLine = false }
        return VStack(spacing: 0) {
            HStack(spacing: 18 * scale) {
                QuizLevelChip(q: q, scale: scale)
                if let s = q.song {
                    Text(s.title).fontWeight(.bold)
                    Text(s.artist).opacity(0.6)
                }
                Spacer()
                if q.players.count > 1 || q.format != .entrainement { QuizScoreboard(q: q, scale: scale * 0.85) }
            }
            .font(.system(size: 28 * scale, weight: .semibold))
            Spacer(minLength: 0)
            if !lines.isEmpty {
                LyricsColumn(lyrics: Lyrics(kind: .word, source: .embedded, lines: lines), clock: time, settings: tv, singers: [], scale: scale)
            }
            if approach, let blank = q.blank {
                VStack(spacing: 22 * scale) {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
                        Text(say("À vous !"))
                            .font(.system(size: 40 * scale, weight: .heavy, design: .rounded))
                            .foregroundStyle(QuizLook.gold)
                            .opacity(0.6 + 0.4 * sin(tl.date.timeIntervalSinceReferenceDate * 3))
                    }
                    QuizSlots(blank: blank, words: nil, verdicts: nil, expected: nil, revealed: 0, locked: false, showLetters: model.quizSettings.showLetterCount, size: 52 * scale, scale: scale)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .padding(.bottom, 30 * scale)
            }
            Spacer(minLength: 0)
        }
        .animation(.easeInOut(duration: 0.6), value: approach)
    }
}

// MARK: Slots

/// The row of glass capsules standing for the missing words.
struct QuizSlots: View {
    var blank: QuizBlank
    var words: [String]?
    var verdicts: [Bool]?
    var expected: [String]?
    var revealed: Int
    var locked: Bool
    var showLetters: Bool
    var size: CGFloat
    var scale: CGFloat

    var body: some View {
        FlowRow(spacing: size * 0.32, lineSpacing: size * 0.55) {
            ForEach(0..<blank.wordCount, id: \.self) { i in
                slot(i)
            }
        }
    }

    private func slot(_ i: Int) -> some View {
        let hint = blank.hints.first { $0.index == i }
        let typed = words.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? ""
        let flipped = verdicts != nil && i < revealed
        let right = verdicts.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? false
        let letters = blank.letterCounts.indices.contains(i) ? blank.letterCounts[i] : 4
        let mask = blank.masks.indices.contains(i) ? blank.masks[i] : String(repeating: "_", count: letters)
        let width = max(CGFloat(max(letters, 2)) * size * 0.6, size * 1.6) + size * 0.7
        let border: Color = flipped ? (right ? QuizLook.right : QuizLook.wrong) : (locked || hint?.kind == "word" ? QuizLook.gold : .white.opacity(0.25))
        let shown: String = {
            if hint?.kind == "word" { return hint?.text ?? typed }
            if !typed.isEmpty { return typed }
            if hint?.kind == "initial", let h = hint?.text { return h + "…" }
            return ""
        }()
        return VStack(spacing: size * 0.18) {
            ZStack {
                Capsule()
                    .fill(flipped ? (right ? QuizLook.right : QuizLook.wrong).opacity(0.85) : .clear)
                Text(shown)
                    .font(.system(size: size, weight: .bold, design: .rounded))
                    .foregroundStyle(flipped ? Color.black.opacity(0.82) : (hint?.kind == "word" ? QuizLook.right : .white))
                    .opacity(shown.isEmpty ? 0 : (hint?.kind == "initial" && typed.isEmpty ? 0.5 : 1))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, size * 0.3)
                    .contentTransition(.interpolate)
            }
            .frame(width: width, height: size * 1.45)
            .glassEffect(.regular, in: .capsule)
            .overlay(Capsule().strokeBorder(border, lineWidth: max(2, 3 * scale)))
            .modifier(FlipIn(done: flipped))
            if flipped, !right, let e = expected, e.indices.contains(i) {
                Text(e[i])
                    .font(.system(size: size * 0.62, weight: .heavy, design: .rounded))
                    .foregroundStyle(QuizLook.gold)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if showLetters {
                HStack(spacing: size * 0.08) {
                    ForEach(Array(mask.enumerated()), id: \.offset) { _, ch in
                        if ch == "_" {
                            Circle().fill(.white.opacity(0.5)).frame(width: size * 0.11, height: size * 0.11)
                        } else {
                            Text(String(ch)).font(.system(size: size * 0.3, weight: .bold)).opacity(0.6)
                        }
                    }
                }
                .frame(height: size * 0.62)
            } else {
                Color.clear.frame(height: size * 0.62)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: flipped)
        .animation(.easeOut(duration: 0.15), value: shown)
    }
}

/// A slot turns over on its horizontal axis when its verdict lands.
struct FlipIn: ViewModifier, @MainActor Animatable {
    var progress: Double
    init(done: Bool) { progress = done ? 1 : 0 }
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(progress > 0 && progress < 1 ? sin(progress * .pi) * 80 : 0), axis: (1, 0, 0), perspective: 0.5)
    }
}

// MARK: Blank, suspense and reveal

struct QuizBlankStage: View {
    var q: QuizState
    var settings: QuizSettings
    var now: Date
    var scale: CGFloat

    var body: some View {
        let age = now.timeIntervalSince(q.phaseStartedAt)
        let blank = q.blank ?? QuizBlank(wordCount: 0, letterCounts: [], masks: [], startMs: 0)
        let size: CGFloat = (blank.wordCount > 8 ? 54 : 70) * scale
        let push = q.phase == .suspense ? 1 + min(0.08, age * 0.025) : 1
        let party = q.format == .ensemble
        let revealing = q.verdicts != nil
        VStack(spacing: 44 * scale) {
            HStack(alignment: .top) {
                QuizLevelChip(q: q, scale: scale)
                Spacer()
                QuizScoreboard(q: q, scale: scale * 0.85)
            }
            Spacer(minLength: 0)
            if let last = q.lines?.last {
                Text(last.text)
                    .font(.system(size: 40 * scale, weight: .semibold, design: .rounded))
                    .opacity(q.phase == .suspense || revealing ? 0.3 : 0.55)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            if party {
                partySlots(blank: blank, size: size)
            } else {
                let id = q.currentPlayerIDs.first ?? ""
                let g = q.guesses[id]
                QuizSlots(blank: blank, words: settings.showLiveGuessOnTV || revealing ? g?.words : nil, verdicts: q.verdicts?[id], expected: q.expectedWords,
                          revealed: q.revealedCount, locked: g?.locked == true, showLetters: settings.showLetterCount, size: size, scale: scale)
                    .scaleEffect(push)
                    .background(alignment: .bottom) { reflection }
                status(for: id)
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .topTrailing) {
            if let end = q.timerEndsAt, !revealing, q.phase != .suspense { timer(end) }
        }
        .overlay(alignment: .trailing) {
            if q.stage == .finale { QuizFinaleLadder(q: q, scale: scale * 0.8) }
        }
    }

    private var reflection: some View {
        Ellipse()
            .fill(RadialGradient(colors: [QuizLook.amber.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: 500 * scale))
            .frame(width: 1100 * scale, height: 120 * scale)
            .offset(y: 90 * scale)
            .blur(radius: 20 * scale)
            .allowsHitTesting(false)
    }

    @ViewBuilder private func status(for id: String) -> some View {
        let g = q.guesses[id]
        let listening = q.listening[id] == true
        Group {
            switch q.phase {
            case .stopped, .answering:
                if q.recognition?.typingOnly == true {
                    Label(say("Réponse sur la tablette"), systemImage: "keyboard")
                } else if listening {
                    HStack(spacing: 14 * scale) {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: true)
                        Text(say("J'écoute…"))
                    }
                } else {
                    Label(say("Chantez la suite !"), systemImage: "music.mic")
                }
            case .locked:
                Label(say("Réponse validée"), systemImage: "lock.fill").foregroundStyle(QuizLook.gold)
            case .suspense:
                Text("…").font(.system(size: 60 * scale, weight: .black))
            default:
                EmptyView()
            }
        }
        .font(.system(size: 32 * scale, weight: .semibold, design: .rounded))
        .opacity(g?.locked == true || q.phase != .suspense ? 0.85 : 0.6)
    }

    /// Party game: the shape of the line, then one row per player (hidden words until the reveal).
    @ViewBuilder private func partySlots(blank: QuizBlank, size: CGFloat) -> some View {
        let revealing = q.verdicts != nil
        if revealing, let e = q.expectedWords {
            HStack(spacing: size * 0.3) {
                ForEach(Array(e.enumerated()), id: \.offset) { i, w in
                    Text(i < q.revealedCount ? w : String(repeating: "•", count: min(6, max(2, w.count))))
                        .foregroundStyle(i < q.revealedCount ? QuizLook.gold : .white.opacity(0.4))
                }
            }
            .font(.system(size: size * 0.8, weight: .black, design: .rounded))
            .animation(.spring(response: 0.4, dampingFraction: 0.7), value: q.revealedCount)
        } else {
            QuizSlots(blank: blank.seen(by: nil), words: nil, verdicts: nil, expected: nil, revealed: 0, locked: false, showLetters: settings.showLetterCount, size: size, scale: scale)
        }
        VStack(spacing: 18 * scale) {
            ForEach(q.players) { p in
                let g = q.guesses[p.id]
                HStack(spacing: 20 * scale) {
                    QuizPlayerPill(player: p, score: nil, active: g?.locked == true, scale: scale * 0.85)
                        .frame(width: 360 * scale, alignment: .trailing)
                    if revealing {
                        let v = q.verdicts?[p.id] ?? []
                        HStack(spacing: 14 * scale) {
                            ForEach(Array((g?.words ?? []).enumerated()), id: \.offset) { i, w in
                                let shown = i < q.revealedCount
                                Text(w.isEmpty ? "—" : w)
                                    .foregroundStyle(shown ? (v.indices.contains(i) && v[i] ? QuizLook.right : QuizLook.wrong) : .white)
                            }
                        }
                        .font(.system(size: 34 * scale, weight: .bold, design: .rounded))
                    } else {
                        Image(systemName: g?.locked == true ? "lock.fill" : (q.listening[p.id] == true ? "waveform" : "ellipsis"))
                            .font(.system(size: 30 * scale, weight: .bold))
                            .foregroundStyle(g?.locked == true ? QuizLook.gold : .white.opacity(0.6))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: 1300 * scale)
    }

    private func timer(_ end: Date) -> some View {
        let total = max(1, settings.answerSeconds)
        let left = max(0, end.timeIntervalSince(now))
        return ZStack {
            Circle().stroke(.white.opacity(0.15), lineWidth: 6 * scale)
            Circle().trim(from: 0, to: left / total)
                .stroke(left < 5 ? QuizLook.wrong : QuizLook.gold, style: StrokeStyle(lineWidth: 6 * scale, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int(left.rounded(.up)))").font(.system(size: 30 * scale, weight: .bold, design: .rounded)).monospacedDigit()
        }
        .frame(width: 90 * scale, height: 90 * scale)
        .padding(.top, 90 * scale)
    }
}

// MARK: Outcome

struct QuizOutcome: View {
    var q: QuizState
    var now: Date
    var clockOffset: TimeInterval
    var scale: CGFloat

    var body: some View {
        let age = now.timeIntervalSince(q.phaseStartedAt)
        let ids = q.format == .ensemble ? q.players.map(\.id) : q.currentPlayerIDs
        let bell = q.bellRang == true
        let winners = ids.filter { QuizStage.allRight(q.verdicts?[$0]) || bell }
        let win = !winners.isEmpty
        let colors = winners.compactMap { q.player($0) }.map { QuizLook.color($0.colorHex) } + [QuizLook.gold, QuizLook.amber]
        ZStack {
            if win {
                QuizCelebration(start: q.phaseStartedAt, clockOffset: clockOffset, colors: colors, scale: scale)
                    .padding(.horizontal, -140 * scale).padding(.vertical, -80 * scale)
                ScoreShowEffects(start: q.phaseStartedAt, clockOffset: clockOffset, key: "\(q.gameID)-\(q.round)", tier: q.inFinale ? .legend : .fireworks,
                                 colors: colors, confetti: false, scale: scale, focus: UnitPoint(x: 0.5, y: 0.42))
                    .padding(.horizontal, -140 * scale).padding(.vertical, -80 * scale)
                LinearGradient(colors: [.clear, QuizLook.gold.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 500 * scale)
                    .offset(x: (age * 1.6 - 0.8) * 1400 * scale)
                    .blendMode(.plusLighter)
                    .opacity(age < 1.4 ? 1 : 0)
                    .allowsHitTesting(false)
            }
            VStack(spacing: 36 * scale) {
                Text(headline(win: win, bell: bell))
                    .font(.system(size: 110 * scale, weight: .black, design: .rounded))
                    .foregroundStyle(win ? AnyShapeStyle(LinearGradient(colors: [.white, QuizLook.gold, Color(hex: "#FF7A2E")], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(.white))
                    .shadow(color: (win ? QuizLook.gold : .black).opacity(0.6), radius: 30 * scale)
                    .quizFlipIn(age, scale: scale)
                if let e = q.expectedWords {
                    expected(e).opacity(ScoreShow.appear(age, at: 0.4))
                }
                if q.stage == .finale {
                    QuizCagnotteChip(amount: q.finaleSecured ?? 0, scale: scale * 1.4).opacity(ScoreShow.appear(age, at: 0.9))
                }
                if let pts = q.roundPoints, !q.practice {
                    HStack(spacing: 24 * scale) {
                        ForEach(ids, id: \.self) { id in
                            if let p = q.player(id), let n = pts[id], n != 0 {
                                HStack(spacing: 10 * scale) {
                                    Circle().fill(QuizLook.color(p.colorHex)).frame(width: 16 * scale, height: 16 * scale)
                                    Text(p.name)
                                    Text(n > 0 ? "+\(n)" : "\(n)").foregroundStyle(n > 0 ? QuizLook.gold : QuizLook.wrong).monospacedDigit()
                                }
                                .font(.system(size: 36 * scale, weight: .heavy, design: .rounded))
                                .padding(.horizontal, 24 * scale).padding(.vertical, 12 * scale)
                                .glassEffect(.regular, in: .capsule)
                                .offset(y: -40 * scale * ScoreShow.easeOut(ScoreShow.appear(age, at: 1.4, over: 0.8)))
                                .opacity(ScoreShow.appear(age, at: 0.8))
                            }
                        }
                    }
                }
                QuizScoreboard(q: q, scale: scale).opacity(ScoreShow.appear(age, at: 1.2))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension QuizOutcome {
    func headline(win: Bool, bell: Bool) -> String {
        let name = q.currentPlayerIDs.first.flatMap(q.player)?.name ?? ""
        if bell { return say("\(name) passe devant !") }
        switch q.stage {
        case .common?:
            return win ? say("Ligne juste !") : say("Arrêt sur ce mot")
        case .finale?:
            return win ? say("Palier franchi !") : say("La finale s'arrête là")
        default:
            return win ? (q.format == .ensemble ? say("Bravo !") : say("C'est la suite !")) : say("Pas tout à fait…")
        }
    }

    /// The missing words; on the shared song, the words up to the stop, the wrong one in colour.
    @ViewBuilder func expected(_ e: [String]) -> some View {
        let id = q.currentPlayerIDs.first ?? ""
        let v = q.verdicts?[id] ?? []
        if q.stage == .common, q.format != .ensemble {
            let shown = max(1, min(e.count, q.revealedCount))
            HStack(spacing: 18 * scale) {
                ForEach(0..<shown, id: \.self) { i in
                    Text(e[i]).foregroundStyle(v.indices.contains(i) && !v[i] ? QuizLook.wrong : .white)
                }
                if shown < e.count { Text("…").opacity(0.5) }
            }
            .font(.system(size: 54 * scale, weight: .bold, design: .rounded))
        } else {
            Text(e.joined(separator: " "))
                .font(.system(size: 54 * scale, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
        }
    }
}

extension QuizStage {
    static func allRight(_ v: [Bool]?) -> Bool { guard let v, !v.isEmpty else { return false }; return v.allSatisfy { $0 } }
}

// MARK: Finale, duel, game over

struct QuizFinaleOffer: View {
    var q: QuizState
    var scale: CGFloat

    var body: some View {
        if q.format == .parcours { parcoursOffer } else { matchOffer }
    }

    /// Parcours: the whole score doubled or halved on one last song.
    private var parcoursOffer: some View {
        let score = q.scores[q.currentPlayerIDs.first ?? ""] ?? 0
        return VStack(spacing: 40 * scale) {
            Text(say("Quitte ou double"))
                .font(.system(size: 110 * scale, weight: .black, design: .rounded))
                .foregroundStyle(QuizLook.gold)
                .shadow(color: QuizLook.amber.opacity(0.6), radius: 30 * scale)
            Text(say("\(score) points en jeu")).font(.system(size: 48 * scale, weight: .bold, design: .rounded))
            HStack(spacing: 60 * scale) {
                option(say("Je m'arrête"), detail: say("\(score) points"), symbol: "hand.raised.fill")
                option(say("Quitte ou double"), detail: say("\(score * 2) ou \(score / 2) points"), symbol: "flame.fill")
            }
            Text(say("Le choix se fait sur la tablette")).font(.system(size: 28 * scale, weight: .medium)).opacity(0.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var matchOffer: some View {
        let secured = q.finaleSecured ?? 0
        let stake = q.finaleStake ?? 0
        let double = (q.finaleStep ?? 0) >= (q.finaleValues?.count ?? 5)
        let fr = Locale(identifier: "fr_FR")
        HStack(spacing: 80 * scale) {
            VStack(spacing: 40 * scale) {
                Text(double ? say("Quitte ou double ?") : say("Je m'arrête ou je continue ?"))
                    .font(.system(size: 84 * scale, weight: .black, design: .rounded))
                    .foregroundStyle(QuizLook.gold)
                    .shadow(color: QuizLook.amber.opacity(0.6), radius: 30 * scale)
                    .multilineTextAlignment(.center)
                QuizCagnotteChip(amount: secured, scale: scale * 1.4)
                HStack(spacing: 60 * scale) {
                    option(say("Je m'arrête"), detail: say("Je garde \(secured.formatted(.number.locale(fr))) pts"), symbol: "hand.raised.fill")
                    option(say("Je continue"), detail: double ? say("\(stake.formatted(.number.locale(fr))) ou 0") : say("Palier à \(stake.formatted(.number.locale(fr))) pts"),
                           symbol: "flame.fill")
                }
                Text(double ? say("Une erreur et la finale ne rapporte rien") : say("Une erreur : on garde le dernier palier"))
                    .font(.system(size: 28 * scale, weight: .semibold)).opacity(0.75)
                Text(say("Le choix se fait sur la tablette")).font(.system(size: 24 * scale, weight: .medium)).opacity(0.55)
            }
            if !double { QuizFinaleLadder(q: q, scale: scale) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func option(_ title: String, detail: String, symbol: String) -> some View {
        VStack(spacing: 18 * scale) {
            Image(systemName: symbol).font(.system(size: 64 * scale)).foregroundStyle(QuizLook.gold)
            Text(title).font(.system(size: 44 * scale, weight: .heavy, design: .rounded))
            Text(detail).font(.system(size: 28 * scale, weight: .semibold)).opacity(0.75)
        }
        .frame(width: 480 * scale, height: 300 * scale)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 44 * scale))
    }
}

/// Between duel turns: the score and the next blank's length.
struct QuizDuelNext: View {
    var q: QuizState
    var scale: CGFloat

    var body: some View {
        VStack(spacing: 44 * scale) {
            Text(say("Duel")).font(.system(size: 40 * scale, weight: .bold, design: .rounded)).tracking(8 * scale).foregroundStyle(QuizLook.gold)
            QuizScoreboard(q: q, scale: scale * 1.4)
            if let n = q.duelWords {
                Text(say("Prochaine manche : \(n) mots")).font(.system(size: 54 * scale, weight: .heavy, design: .rounded))
            }
            if let p = q.currentPlayerIDs.first.flatMap(q.player) {
                Text(say("À \(p.name) de chanter")).font(.system(size: 40 * scale, weight: .bold, design: .rounded)).foregroundStyle(QuizLook.color(p.colorHex))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Two songs, titles shown: the player keeps one.
struct QuizSongChoice: View {
    var q: QuizState
    var age: Double
    var scale: CGFloat

    var body: some View {
        let name = q.currentPlayerIDs.first.flatMap(q.player)?.name ?? ""
        VStack(spacing: 50 * scale) {
            QuizScoreboard(q: q, scale: scale)
            if let theme = q.themes.first(where: { $0.id == q.chosenThemeID }) {
                Text(say("\(say(theme.name).uppercased()) · \(theme.points ?? 0) POINTS"))
                    .font(.system(size: 28 * scale, weight: .bold, design: .rounded)).tracking(5 * scale).foregroundStyle(QuizLook.gold)
            } else if q.stage == .finale {
                Text(say("LA FINALE")).font(.system(size: 28 * scale, weight: .bold, design: .rounded)).tracking(5 * scale).foregroundStyle(QuizLook.gold)
            }
            Text(say("\(name) choisit sa chanson"))
                .font(.system(size: 56 * scale, weight: .heavy, design: .rounded))
            HStack(spacing: 60 * scale) {
                ForEach(Array((q.songChoices ?? []).enumerated()), id: \.element.id) { i, song in
                    VStack(spacing: 16 * scale) {
                        Image(systemName: "music.note").font(.system(size: 60 * scale, weight: .semibold)).foregroundStyle(QuizLook.gold)
                        Text(song.title).font(.system(size: 50 * scale, weight: .black, design: .rounded)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
                        Text(song.artist).font(.system(size: 32 * scale, weight: .semibold)).opacity(0.75).lineLimit(1)
                    }
                    .padding(40 * scale)
                    .frame(width: 620 * scale, height: 380 * scale)
                    .glassEffect(.regular.tint(QuizLook.amber.opacity(0.08)), in: RoundedRectangle(cornerRadius: 52 * scale))
                    .scaleEffect(0.8 + 0.2 * ScoreShow.pop(age, at: 0.2 + Double(i) * 0.2))
                    .opacity(ScoreShow.appear(age, at: 0.2 + Double(i) * 0.2))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The card between the parts of a match: the shared song (who sings, who is isolated) or the finale.
struct QuizRoundIntro: View {
    var q: QuizState
    var age: Double
    var scale: CGFloat

    var body: some View {
        let singer = q.currentPlayerIDs.first.flatMap(q.player)
        let isolated = (q.isolatedIDs ?? []).compactMap(q.player)
        VStack(spacing: 44 * scale) {
            Text((q.stage?.title ?? say("La suite")).uppercased())
                .font(.system(size: 40 * scale, weight: .bold, design: .rounded)).tracking(8 * scale).foregroundStyle(QuizLook.gold)
                .opacity(ScoreShow.appear(age, at: 0))
            if q.stage == .finale {
                if let singer {
                    Text(say("\(singer.name) joue la finale"))
                        .font(.system(size: 76 * scale, weight: .black, design: .rounded))
                        .opacity(ScoreShow.appear(age, at: 0.3))
                }
                if let t = q.title.map(say) {
                    Text(t).font(.system(size: 44 * scale, weight: .heavy, design: .rounded)).foregroundStyle(QuizLook.gold)
                        .padding(.horizontal, 36 * scale).padding(.vertical, 14 * scale)
                        .glassEffect(.regular.tint(QuizLook.gold.opacity(0.2)), in: .capsule)
                        .opacity(ScoreShow.appear(age, at: 0.8))
                }
                Text(say("Cinq paliers dans la même chanson : 1 000, 2 000, 5 000, 10 000, 20 000 points sur la cagnotte"))
                    .font(.system(size: 32 * scale, weight: .semibold)).opacity(0.8 * ScoreShow.appear(age, at: 1.2))
                    .multilineTextAlignment(.center)
            } else {
                QuizScoreboard(q: q, scale: scale * 1.3).opacity(ScoreShow.appear(age, at: 0.2))
                if let singer {
                    Text(say("\(singer.name) chante"))
                        .font(.system(size: 76 * scale, weight: .black, design: .rounded))
                        .foregroundStyle(QuizLook.color(singer.colorHex))
                        .opacity(ScoreShow.appear(age, at: 0.4))
                }
                if !isolated.isEmpty {
                    Label(say("\(isolated.map(\.name).joined(separator: ", ")) est isolé, sans paroles ni musique"), systemImage: "headphones")
                        .font(.system(size: 36 * scale, weight: .bold, design: .rounded))
                        .padding(.horizontal, 30 * scale).padding(.vertical, 14 * scale)
                        .glassEffect(.regular, in: .capsule)
                        .opacity(ScoreShow.appear(age, at: 0.8))
                }
                Text(say("Chaque mot juste à la suite rapporte 1 point. Au premier mot faux, le tour s'arrête."))
                    .font(.system(size: 30 * scale, weight: .semibold)).opacity(0.75 * ScoreShow.appear(age, at: 1.2))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 80 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct QuizGameOver: View {
    var q: QuizState
    var age: Double
    var clockOffset: TimeInterval
    var scale: CGFloat

    var body: some View {
        let winners = (q.winnerIDs ?? []).compactMap { q.player($0) }
        let top = q.players.map { q.scores[$0.id] ?? 0 }.max() ?? 0
        let leaders = q.players.filter { (q.scores[$0.id] ?? 0) == top }
        let lead = winners.first ?? (top > 0 && leaders.count == 1 ? leaders.first : nil)
        let finale = q.format == .match && q.stage == .finale
        let total = finale ? q.finaleSecured ?? 0 : lead.map { q.scores[$0.id] ?? 0 } ?? 0
        let count = Int((Double(total) * ScoreShow.easeOut((age - 0.8) / 2)).rounded())
        let colors = winners.map { QuizLook.color($0.colorHex) } + [QuizLook.gold, QuizLook.amber]
        ZStack {
            if !q.practice, total > 0 || !winners.isEmpty {
                QuizCelebration(start: q.phaseStartedAt, clockOffset: clockOffset, colors: colors, scale: scale, intensity: 1)
                    .padding(.horizontal, -140 * scale).padding(.vertical, -80 * scale)
            }
            if !q.practice, total > 0 {
                ScoreShowEffects(start: q.phaseStartedAt.addingTimeInterval(1.3), clockOffset: clockOffset, key: q.gameID, tier: q.title != nil ? .legend : .fireworks,
                                 colors: colors, confetti: true, scale: scale, focus: UnitPoint(x: 0.5, y: 0.38))
                    .padding(.horizontal, -140 * scale).padding(.vertical, -80 * scale)
            }
            VStack(spacing: 30 * scale) {
                QuizWordmark(size: 70 * scale)
                if let lead {
                    HStack(spacing: 16 * scale) {
                        Circle().fill(QuizLook.color(lead.colorHex)).frame(width: 30 * scale, height: 30 * scale)
                        Text(winners.count > 1 ? winners.map(\.name).joined(separator: " & ") : lead.name)
                    }
                    .font(.system(size: 64 * scale, weight: .heavy, design: .rounded))
                    .opacity(ScoreShow.appear(age, at: 0.3))
                } else {
                    Text(q.players.count > 1 && top > 0 ? say("Égalité !") : say("Partie terminée"))
                        .font(.system(size: 64 * scale, weight: .heavy, design: .rounded))
                        .opacity(ScoreShow.appear(age, at: 0.3))
                }
                if finale {
                    Text(say("points gagnés pour la cagnotte")).font(.system(size: 34 * scale, weight: .bold, design: .rounded)).opacity(0.75 * ScoreShow.appear(age, at: 0.6))
                }
                if !q.practice {
                    Text("\(count)")
                        .font(.system(size: 220 * scale, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .quizFlipIn(age, at: 0.7, scale: scale)
                        .foregroundStyle(LinearGradient(colors: [.white, QuizLook.gold], startPoint: .top, endPoint: .bottom))
                        .shadow(color: QuizLook.gold.opacity(0.5), radius: 30 * scale)
                }
                if let title = q.title.map(say) {
                    Text(title)
                        .font(.system(size: 54 * scale, weight: .black, design: .rounded))
                        .foregroundStyle(QuizLook.gold)
                        .padding(.horizontal, 40 * scale).padding(.vertical, 16 * scale)
                        .glassEffect(.regular.tint(QuizLook.gold.opacity(0.2)), in: .capsule)
                        .scaleEffect(0.6 + 0.4 * ScoreShow.pop(age, at: 3))
                        .opacity(ScoreShow.appear(age, at: 3, over: 0.2))
                }
                moments.opacity(ScoreShow.appear(age, at: 3.6))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The run's levels with their themes, or the scoreboard when several played.
    @ViewBuilder private var moments: some View {
        if q.format == .parcours, q.ladder.contains(where: { $0.right != nil }) {
            HStack(spacing: 18 * scale) {
                ForEach(Array(q.ladder.enumerated()), id: \.offset) { _, r in
                    if let right = r.right {
                        VStack(spacing: 6 * scale) {
                            Image(systemName: right ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(right ? QuizLook.right : QuizLook.wrong)
                            Text(r.theme ?? "\(r.level)").lineLimit(1)
                            Text("\(r.level)").opacity(0.6)
                        }
                        .font(.system(size: 24 * scale, weight: .semibold, design: .rounded))
                        .padding(18 * scale)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22 * scale))
                    }
                }
            }
        } else if q.format == .match {
            VStack(spacing: 18 * scale) {
                HStack(spacing: 18 * scale) {
                    ForEach(q.players) { p in QuizPlayerPill(player: p, score: q.scores[p.id] ?? 0, active: q.winnerIDs?.contains(p.id) == true, scale: scale) }
                }
                if let c = q.champion {
                    Label(say("\(c.name) : \(c.streak) victoire\(c.streak > 1 ? "s" : "") · cagnotte \((c.cagnotte ?? 0).formatted(.number.locale(Locale(identifier: "fr_FR")))) pts"),
                          systemImage: "crown.fill")
                        .font(.system(size: 30 * scale, weight: .bold, design: .rounded))
                        .foregroundStyle(QuizLook.gold)
                }
            }
        } else if q.players.count > 1 {
            QuizScoreboard(q: q, scale: scale)
        }
    }
}
