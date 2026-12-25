import SingCore
import SwiftUI

/// The TV during "Le Grand Show". Timed effects follow the Mac's clock, so every screen plays in step.
struct ShowStage: View {
    var model: TVStageModel
    var time: () -> TimeInterval
    var scale: CGFloat

    var body: some View {
        let s = model.show
        ZStack {
            QuizBackdrop(dim: s?.phase == .singing ? 0.25 : 0.05, spotlights: s?.phase != .singing)
                .padding(.horizontal, -140 * scale).padding(.vertical, -80 * scale)
            Group {
                if let s, !s.suspended {
                    screen(s).id(key(s)).transition(.blurFade)
                } else {
                    ShowHomeStage(model: model, scale: scale).transition(.blurFade)
                }
            }
            .animation(.easeInOut(duration: 0.6), value: s.map(key))
            if let s, let e = s.event { ShowToast(event: e, color: s.player(e.playerID).map { Color(hex: $0.colorHex) } ?? ShowLook.gold, clockOffset: model.clockOffset, scale: scale) }
            if s?.paused == true {
                Image(systemName: "pause.fill").font(.system(size: 90 * scale, weight: .bold)).padding(50 * scale)
                    .background(ShowLook.ink.opacity(0.8), in: .circle)
            }
        }
    }

    private func key(_ s: ShowState) -> String {
        switch s.phase {
        case .question, .buzzed: "q\(s.blind?.index ?? 0)"
        case .singOffer, .singNext: "sing"
        default: s.phase.rawValue + s.segment.rawValue + "\(s.evening?.index ?? 0)\(s.blind?.index ?? 0)"
        }
    }

    @ViewBuilder private func screen(_ s: ShowState) -> some View {
        switch s.phase {
        case .lobby: ShowLobby(s: s, model: model, scale: scale)
        case .title, .countdown: ShowTitleCard(s: s, model: model, scale: scale)
        case .singing: ShowSinging(s: s, model: model, time: time, scale: scale)
        case .question, .buzzed: BlindQuestionStage(s: s, model: model, scale: scale)
        case .reveal: BlindRevealStage(s: s, model: model, scale: scale)
        case .singOffer, .singNext: BlindSingStage(s: s, model: model, scale: scale)
        case .results: ShowPodium(s: s, title: s.segment.title, final: false, clockOffset: model.clockOffset, scale: scale)
        case .scoreboard: ShowProgrammeStage(s: s, model: model, scale: scale)
        case .ceremony: ShowCeremony(s: s, clockOffset: model.clockOffset, scale: scale)
        case .gameOver: ShowPodium(s: s, title: s.kind.title, final: true, clockOffset: model.clockOffset, scale: scale)
        case .suspended: ShowHomeStage(model: model, scale: scale)
        }
    }
}

// MARK: Pieces

struct ShowPanel<Content: View>: View {
    var color: Color = ShowLook.panel
    var corner: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        content.background(color, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// A face: the player's emoji or initial on their colour.
public struct ShowFace: View {
    var name: String
    var emoji: String?
    var colorHex: String
    var size: CGFloat

    public init(_ p: ShowPlayer, size: CGFloat) {
        name = p.name
        emoji = p.emoji
        colorHex = p.colorHex
        self.size = size
    }

    public var body: some View {
        Text(emoji ?? String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.46, weight: .black, design: .rounded))
            .foregroundStyle(ShowLook.ink)
            .frame(width: size, height: size)
            .background(Color(hex: colorHex), in: .circle)
    }
}

/// Counts down to a date on the Mac's clock.
struct ShowClock: View {
    var end: Date
    var clockOffset: TimeInterval
    var size: CGFloat
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { tl in
            Text("\(max(0, Int(end.timeIntervalSince(tl.date.addingTimeInterval(clockOffset)).rounded(.up))))")
                .font(.system(size: size, weight: .black, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
        }
    }
}

struct ShowToast: View {
    var event: QuizEvent
    var color: Color
    var clockOffset: TimeInterval
    var scale: CGFloat
    var body: some View {
        SettlingTimeline(until: event.at.addingTimeInterval(4 - clockOffset), rest: 5) { date in
            let age = date.addingTimeInterval(clockOffset).timeIntervalSince(event.at)
            if age < 4 {
                Text(say(event.text))
                    .font(.system(size: 34 * scale, weight: .heavy, design: .rounded)).foregroundStyle(ShowLook.ink)
                    .padding(.horizontal, 34 * scale).padding(.vertical, 16 * scale)
                    .background(color, in: .capsule)
                    .scaleEffect(0.7 + 0.3 * ScoreShow.pop(age, at: 0))
                    .opacity(age > 3.5 ? max(0, (4 - age) / 0.5) : 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Bars that move past each other as points come in.
public struct ShowRankingBars: View {
    var ranks: [ShowRank]
    var top: Int
    var scale: CGFloat
    var most: Int
    var highlight: Set<String>

    public init(ranks: [ShowRank], top: Int = 10_000, scale: CGFloat, most: Int = 8, highlight: Set<String> = []) {
        self.ranks = ranks
        self.top = top
        self.scale = scale
        self.most = most
        self.highlight = highlight
    }

    public var body: some View {
        let small = ranks.count > 6
        VStack(spacing: (small ? 8 : 12) * scale) {
            ForEach(ranks.prefix(most)) { r in
                let c = Color(hex: r.colorHex)
                HStack(spacing: 14 * scale) {
                    Text("\(r.place)").font(.system(size: (small ? 26 : 34) * scale, weight: .black, design: .rounded)).foregroundStyle(c).frame(width: 40 * scale)
                    VStack(alignment: .leading, spacing: 5 * scale) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(say(r.name)).fontWeight(.heavy).lineLimit(1).minimumScaleFactor(0.7)
                            Spacer(minLength: 8 * scale)
                            Text(r.points.formatted()).fontWeight(.black).monospacedDigit().contentTransition(.numericText())
                        }
                        .font(.system(size: (small ? 22 : 27) * scale, design: .rounded))
                        GeometryReader { g in
                            Capsule().fill(.white.opacity(0.12))
                                .overlay(alignment: .leading) { Capsule().fill(c).frame(width: max(g.size.height, g.size.width * min(1, CGFloat(r.points) / CGFloat(max(1, top))))) }
                        }
                        .frame(height: (small ? 8 : 12) * scale)
                    }
                }
                .padding(.horizontal, 16 * scale).padding(.vertical, (small ? 7 : 11) * scale)
                .background(highlight.contains(r.id) ? c.opacity(0.25) : ShowLook.ink.opacity(0.55), in: RoundedRectangle(cornerRadius: 20 * scale, style: .continuous))
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: ranks)
    }
}

// MARK: Home and lobby

struct ShowHomeStage: View {
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        HStack(spacing: 80 * scale) {
            VStack(alignment: .leading, spacing: 26 * scale) {
                Text(say("Le Grand Show")).font(.system(size: 128 * scale, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                Text(model.showResumable ? say("Une partie est en pause : reprenez-la depuis une tablette.") : say("Lancez une partie depuis une tablette."))
                    .font(.system(size: 34 * scale, weight: .semibold)).opacity(0.8)
                HStack(spacing: 18 * scale) {
                    ForEach(ShowKind.allCases, id: \.self) { k in
                        VStack(alignment: .leading, spacing: 14 * scale) {
                            Image(systemName: k.symbol).font(.system(size: 44 * scale, weight: .bold))
                            Text(k.title).font(.system(size: 27 * scale, weight: .black, design: .rounded)).lineLimit(2)
                        }
                        .foregroundStyle(ShowLook.ink)
                        .padding(24 * scale)
                        .frame(width: 236 * scale, height: 200 * scale, alignment: .bottomLeading)
                        .background(k.color, in: RoundedRectangle(cornerRadius: 34 * scale, style: .continuous))
                    }
                }
                .padding(.top, 20 * scale)
            }
            if model.settings.showJoinQR { ShowJoinCard(model: model, size: 300, scale: scale) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ShowJoinCard: View {
    var model: TVStageModel
    var size: CGFloat
    var scale: CGFloat
    var body: some View {
        VStack(spacing: 16 * scale) {
            QRCodeView(model.joinURL).padding(18 * scale).background(.white, in: RoundedRectangle(cornerRadius: 26 * scale)).frame(width: size * scale, height: size * scale)
            Text(say("Scannez pour jouer")).font(.system(size: 28 * scale, weight: .heavy, design: .rounded))
            Text(say("Code invité \(model.guestCode)")).font(.system(size: 22 * scale, weight: .medium, design: .monospaced)).opacity(0.75)
        }
        .padding(28 * scale)
        .background(ShowLook.panel, in: RoundedRectangle(cornerRadius: 40 * scale, style: .continuous))
    }
}

struct ShowLobby: View {
    var s: ShowState
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 34 * scale) {
            HStack(spacing: 24 * scale) {
                Image(systemName: s.kind.symbol).font(.system(size: 52 * scale, weight: .bold)).foregroundStyle(ShowLook.ink)
                    .frame(width: 110 * scale, height: 110 * scale).background(s.kind.color, in: RoundedRectangle(cornerRadius: 30 * scale, style: .continuous))
                VStack(alignment: .leading, spacing: 4 * scale) {
                    Text(s.kind.title).font(.system(size: 66 * scale, weight: .black, design: .rounded))
                    Text(say("Prenez votre tablette et votre place")).font(.system(size: 30 * scale, weight: .semibold)).opacity(0.8)
                }
                Spacer()
                if let end = s.timerEndsAt { ShowClock(end: end, clockOffset: model.clockOffset, size: 110 * scale).foregroundStyle(s.kind.color) }
            }
            HStack(alignment: .top, spacing: 30 * scale) {
                if s.teams.isEmpty {
                    block(nil, s.players)
                } else {
                    ForEach(s.teams) { t in block(t, s.members(t.id)) }
                }
                if model.settings.showJoinQR { ShowJoinCard(model: model, size: 210, scale: scale) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            if s.kind != .blind, !s.micless.isEmpty {
                Label(s.kind == .battle ? say("Sans micro, on regarde : allumez celui de votre tablette dans l'application Sing!") : say("Sans micro à soi, on se passe celui de la salle."), systemImage: "mic.slash.fill")
                    .font(.system(size: 28 * scale, weight: .bold)).foregroundStyle(ShowLook.gold)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func block(_ team: ShowTeam?, _ people: [ShowPlayer]) -> some View {
        let c = team.map { Color(hex: $0.colorHex) } ?? s.kind.color
        let many = people.count > 7
        return VStack(alignment: .leading, spacing: (many ? 10 : 16) * scale) {
            if let team { Text(say(team.name)).font(.system(size: 36 * scale, weight: .black, design: .rounded)).foregroundStyle(ShowLook.ink).lineLimit(1).minimumScaleFactor(0.6) }
            FlowRow(spacing: 12 * scale, lineSpacing: 12 * scale, leading: true) {
                ForEach(people) { p in
                    HStack(spacing: 10 * scale) {
                        ShowFace(p, size: (many ? 38 : 52) * scale)
                        Text(p.name).font(.system(size: (many ? 24 : 30) * scale, weight: .heavy, design: .rounded)).lineLimit(1)
                        if s.kind != .blind { Image(systemName: s.micless.contains(p.id) ? "mic.slash" : "mic.fill").font(.system(size: 22 * scale, weight: .bold)).opacity(s.micless.contains(p.id) ? 0.5 : 1) }
                    }
                    .padding(8 * scale).padding(.trailing, 12 * scale)
                    .background(ShowLook.ink.opacity(0.82), in: .capsule)
                    .opacity(p.padID == nil && s.kind == .blind ? 0.6 : 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(28 * scale)
        .frame(maxWidth: .infinity, minHeight: 200 * scale, alignment: .topLeading)
        .background(c, in: RoundedRectangle(cornerRadius: 40 * scale, style: .continuous))
    }
}

// MARK: Title

struct ShowTitleCard: View {
    var s: ShowState
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        let finale = s.evening?.segments[safe: s.evening?.index ?? 0]?.finale == true
        HStack(spacing: 70 * scale) {
            VStack(alignment: .leading, spacing: 22 * scale) {
                if finale {
                    Text(say("La finale compte double")).font(.system(size: 32 * scale, weight: .black, design: .rounded)).foregroundStyle(ShowLook.ink)
                        .padding(.horizontal, 24 * scale).padding(.vertical, 10 * scale).background(ShowLook.gold, in: .capsule)
                }
                Text(s.segment.title).font(.system(size: 150 * scale, weight: .black, design: .rounded)).foregroundStyle(s.segment.color).lineLimit(1).minimumScaleFactor(0.5)
                Text(s.segment.rule).font(.system(size: 40 * scale, weight: .bold, design: .rounded)).opacity(0.9)
                if s.segment == .relay, s.relay?.elimination == true {
                    Text(say("Élimination : le moins juste sort, les deux derniers finissent face à face.")).font(.system(size: 30 * scale, weight: .semibold)).opacity(0.8)
                }
                if !s.singers.isEmpty {
                    HStack(spacing: 18 * scale) {
                        ForEach(s.singers.compactMap { s.player($0) }) { p in
                            ShowFace(p, size: 80 * scale)
                            Text(p.name).font(.system(size: 54 * scale, weight: .black, design: .rounded))
                            if let t = s.team(p.teamID) { Text(say("pour \(say(t.name))")).font(.system(size: 34 * scale, weight: .bold)).foregroundStyle(Color(hex: t.colorHex)) }
                        }
                    }
                }
                if s.phase == .countdown, let id = s.relay?.next?.playerIDs.first ?? s.relay?.current?.playerIDs.first, let p = s.player(id) {
                    ShowNextBanner(player: p, shared: s.sharedMic, count: nil, scale: scale)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 24 * scale) {
                if let song = s.song {
                    Group { if let art = model.artwork { art.resizable().scaledToFill() } else { ArtworkPlaceholder(palette: (song.palette ?? []).map(Color.init(hex:))) } }
                        .frame(width: 380 * scale, height: 380 * scale).clipShape(RoundedRectangle(cornerRadius: 44 * scale, style: .continuous))
                    Text(song.title).font(.system(size: 40 * scale, weight: .black, design: .rounded)).multilineTextAlignment(.center).lineLimit(2)
                    Text(song.artist).font(.system(size: 28 * scale, weight: .semibold)).opacity(0.75).lineLimit(1)
                } else {
                    Image(systemName: s.segment.symbol).font(.system(size: 180 * scale, weight: .bold)).foregroundStyle(ShowLook.ink)
                        .frame(width: 380 * scale, height: 380 * scale).background(s.segment.color, in: RoundedRectangle(cornerRadius: 90 * scale, style: .continuous))
                }
                if s.phase == .countdown, let end = s.timerEndsAt { ShowClock(end: end, clockOffset: model.clockOffset, size: 120 * scale).foregroundStyle(ShowLook.gold) }
            }
            .frame(width: 440 * scale)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "À toi, Léa": the whole room must read it from the sofa.
struct ShowNextBanner: View {
    var player: ShowPlayer
    var shared: Bool
    var count: Int?
    var scale: CGFloat
    var body: some View {
        HStack(spacing: 22 * scale) {
            ShowFace(player, size: 84 * scale).overlay { Circle().strokeBorder(ShowLook.ink, lineWidth: 5 * scale) }
            VStack(alignment: .leading, spacing: 0) {
                Text(shared ? say("Passez le micro à") : say("À toi")).font(.system(size: 28 * scale, weight: .bold, design: .rounded)).opacity(0.8)
                Text(player.name).font(.system(size: 60 * scale, weight: .black, design: .rounded)).lineLimit(1)
            }
            if let count {
                Text("\(count)").font(.system(size: 92 * scale, weight: .black, design: .rounded)).monospacedDigit().frame(minWidth: 80 * scale)
            }
        }
        .foregroundStyle(ShowLook.ink)
        .padding(.leading, 20 * scale).padding(.trailing, 40 * scale).padding(.vertical, 14 * scale)
        .background(Color(hex: player.colorHex), in: .capsule)
    }
}

// MARK: Singing

struct ShowSinging: View {
    var s: ShowState
    var model: TVStageModel
    var time: () -> TimeInterval
    var scale: CGFloat

    private var stage: TVStageModel {
        var m = model
        m.settings.showUpNext = false
        // The show's own points replace the usual score.
        m.settings.showLiveScore = s.segment == .solo && model.settings.showLiveScore
        return m
    }

    var body: some View {
        switch s.segment {
        case .relay:
            VStack(spacing: 20 * scale) {
                RelayBar(s: s, time: time, scale: scale)
                SingingStage(model: stage, time: time, scale: scale)
            }
        case .battle:
            HStack(spacing: 50 * scale) {
                SingingStage(model: stage, time: time, scale: scale)
                BattleBoard(s: s, scores: model.showScores, scale: scale).frame(width: 430 * scale)
            }
        default:
            VStack(spacing: 16 * scale) {
                HStack(spacing: 16 * scale) {
                    ForEach(s.singers.compactMap { s.player($0) }) { p in
                        ShowFace(p, size: 60 * scale)
                        Text(p.name).font(.system(size: 38 * scale, weight: .black, design: .rounded))
                        if let t = s.team(p.teamID) { Text(say("pour \(say(t.name))")).font(.system(size: 28 * scale, weight: .bold)).foregroundStyle(Color(hex: t.colorHex)) }
                    }
                }
                SingingStage(model: stage, time: time, scale: scale)
            }
        }
    }
}

/// Who sings, who is next, the chain and the lives.
struct RelayBar: View {
    var s: ShowState
    var time: () -> TimeInterval
    var scale: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let t = time()
            let r = s.relay ?? ShowRelayState()
            let next = r.next
            // The turn changes on the beat, without waiting for the next state.
            let now = next.map { Double($0.startMs) / 1000 <= t ? $0 : r.current } ?? r.current
            let left = next.map { Double($0.startMs) / 1000 - t } ?? 0
            HStack(spacing: 26 * scale) {
                HStack(spacing: 16 * scale) {
                    if let now, let p = s.player(now.playerIDs.first), now.kind == "solo" {
                        ShowFace(p, size: 84 * scale)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.name).font(.system(size: 50 * scale, weight: .black, design: .rounded)).foregroundStyle(Color(hex: p.colorHex)).lineLimit(1)
                            if let l = r.last {
                                Text(l.passed ? say("Tenu ! +\(l.points)") : r.elimination ? say("Raté") : say("Raté : une vie en moins")).font(.system(size: 26 * scale, weight: .heavy, design: .rounded))
                                    .foregroundStyle(l.passed ? ShowLook.green : ShowLook.wrong)
                            }
                        }
                    } else if let now {
                        ForEach(now.playerIDs.prefix(6).compactMap { s.player($0) }) { ShowFace($0, size: 60 * scale) }
                        Text(now.kind == "duel" ? say("Le duel !") : say("Tous ensemble !")).font(.system(size: 46 * scale, weight: .black, design: .rounded)).foregroundStyle(ShowLook.gold)
                    }
                }
                Spacer(minLength: 0)
                if let next, left > 0, next.kind == "solo", let p = s.player(next.playerIDs.first) {
                    ShowNextBanner(player: p, shared: s.sharedMic, count: max(1, Int(left.rounded(.up))), scale: scale)
                } else if let next, left > 0 {
                    Text(next.kind == "duel" ? say("Le duel !") : say("Tous ensemble !")).font(.system(size: 50 * scale, weight: .black, design: .rounded)).foregroundStyle(ShowLook.ink)
                        .padding(.horizontal, 34 * scale).padding(.vertical, 16 * scale).background(ShowLook.gold, in: .capsule)
                }
                VStack(alignment: .trailing, spacing: 6 * scale) {
                    HStack(spacing: 10 * scale) {
                        Image(systemName: "link").foregroundStyle(ShowLook.gold)
                        Text("\(r.chain)").monospacedDigit().contentTransition(.numericText())
                        Text(say("record \(r.bestChain)")).font(.system(size: 24 * scale, weight: .bold)).opacity(0.7)
                    }
                    .font(.system(size: 44 * scale, weight: .black, design: .rounded))
                    if r.elimination {
                        Text(say("\(s.players.count - r.out.count) en jeu")).font(.system(size: 26 * scale, weight: .bold))
                    } else {
                        HStack(spacing: 8 * scale) {
                            ForEach(0..<max(1, r.maxLives), id: \.self) { i in
                                Image(systemName: i < r.lives ? "heart.fill" : "heart.slash").foregroundStyle(i < r.lives ? ShowLook.wrong : .white.opacity(0.35))
                            }
                        }
                        .font(.system(size: 30 * scale, weight: .bold))
                    }
                }
            }
            .frame(height: 124 * scale)
        }
    }
}

/// The live ranking: it asks for the points at its own pace, so the rest of the stage is never redrawn for them.
struct BattleBoard: View {
    var s: ShowState
    var scores: () -> ShowScores?
    var scale: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let live = scores() ?? ShowScores(ranking: s.ranking, teamRanking: s.teamRanking)
            VStack(spacing: 22 * scale) {
                if !live.teamRanking.isEmpty { ShowRankingBars(ranks: live.teamRanking, scale: scale) }
                ShowRankingBars(ranks: live.ranking, scale: scale * (live.teamRanking.isEmpty ? 1 : 0.82), most: live.teamRanking.isEmpty ? 10 : 8)
                Spacer(minLength: 0)
            }
        }
    }
}

/// The same ranking beside a karaoke song sung by several at once.
struct LiveBattleBoard: View {
    var scores: () -> ShowScores?
    var scale: CGFloat
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            VStack { if let s = scores() { ShowRankingBars(ranks: s.ranking, scale: scale, most: 10) }; Spacer(minLength: 0) }
        }
    }
}

// MARK: Blind test

struct BlindQuestionStage: View {
    var s: ShowState
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        let b = s.blind ?? ShowBlindState(index: 0, total: 1, kind: .riff, mode: .choices, value: 0)
        VStack(spacing: 34 * scale) {
            HStack(spacing: 24 * scale) {
                Image(systemName: b.kind.symbol).font(.system(size: 44 * scale, weight: .bold)).foregroundStyle(ShowLook.ink)
                    .frame(width: 96 * scale, height: 96 * scale).background(ShowLook.violet, in: RoundedRectangle(cornerRadius: 28 * scale, style: .continuous))
                VStack(alignment: .leading, spacing: 2 * scale) {
                    Text(b.kind.title).font(.system(size: 54 * scale, weight: .black, design: .rounded))
                    Text(b.kind.rule).font(.system(size: 28 * scale, weight: .semibold)).opacity(0.8)
                }
                Spacer()
                Text("\(b.index + 1) / \(b.total)").font(.system(size: 34 * scale, weight: .heavy, design: .rounded)).opacity(0.7)
                TimelineView(.periodic(from: .now, by: 0.1)) { tl in
                    Text("\(s.blindValue(at: tl.date.addingTimeInterval(model.clockOffset), settings: model.showSettings))")
                        .font(.system(size: 96 * scale, weight: .black, design: .rounded)).monospacedDigit().foregroundStyle(ShowLook.gold)
                        .frame(minWidth: 250 * scale, alignment: .trailing)
                }
            }
            Spacer(minLength: 0)
            if s.phase == .buzzed, let p = s.player(b.buzzed) {
                buzzed(p, b)
            } else if b.kind == .layers {
                BlindLayers(layer: b.layer ?? 0, points: b.layerPoints ?? [], scale: scale)
            } else if let line = b.line {
                VStack(spacing: 18 * scale) {
                    Text(line.replacingOccurrences(of: "___", with: "▁▁▁▁"))
                        .font(.system(size: 78 * scale, weight: .black, design: .rounded)).multilineTextAlignment(.center).minimumScaleFactor(0.5)
                    if let song = b.lineSong { Text(song).font(.system(size: 32 * scale, weight: .bold)).foregroundStyle(ShowLook.gold) }
                }
            } else {
                BlindWave(playing: s.phase == .question && !s.paused, scale: scale)
            }
            Spacer(minLength: 0)
            if let c = b.choices { BlindChoices(choices: c, correct: nil, scale: scale) }
            footer(b)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func buzzed(_ p: ShowPlayer, _ b: ShowBlindState) -> some View {
        HStack(spacing: 40 * scale) {
            ShowFace(p, size: 190 * scale)
            VStack(alignment: .leading, spacing: 4 * scale) {
                Text(p.name).font(.system(size: 110 * scale, weight: .black, design: .rounded)).foregroundStyle(Color(hex: p.colorHex)).lineLimit(1).minimumScaleFactor(0.5)
                Text(b.aloud ? say("Dis-le à voix haute !") : say("Ta réponse ?")).font(.system(size: 44 * scale, weight: .bold, design: .rounded))
            }
            if let end = s.timerEndsAt { ShowClock(end: end, clockOffset: model.clockOffset, size: 150 * scale).foregroundStyle(ShowLook.gold) }
        }
    }

    private func footer(_ b: ShowBlindState) -> some View {
        HStack(spacing: 12 * scale) {
            ForEach(s.players.prefix(20)) { p in
                let done = b.answered.contains(p.id), out = b.lockedOut.contains(p.id)
                ShowFace(p, size: 56 * scale)
                    .opacity(out ? 0.25 : b.mode == .buzzer || done ? 1 : 0.45)
                    .overlay(alignment: .bottomTrailing) {
                        if done || out {
                            Image(systemName: out ? "xmark" : "checkmark").font(.system(size: 15 * scale, weight: .black)).foregroundStyle(ShowLook.ink)
                                .frame(width: 26 * scale, height: 26 * scale).background(out ? ShowLook.wrong : ShowLook.green, in: .circle)
                        }
                    }
            }
            Spacer()
            Text(b.mode == .buzzer ? say("Buzzez dès que vous savez") : say("Répondez sur votre écran")).font(.system(size: 28 * scale, weight: .bold)).opacity(0.75)
        }
    }
}

/// Four blocks that light up one after the other.
struct BlindLayers: View {
    var layer: Int
    var points: [Int]
    var scale: CGFloat
    static let names = [("Batterie", "circle.grid.cross.fill"), ("Basse", "waveform.path"), ("Instruments", "pianokeys"), ("Voix", "music.mic")]

    var body: some View {
        HStack(alignment: .bottom, spacing: 24 * scale) {
            ForEach(0..<4, id: \.self) { i in
                let on = i <= layer
                VStack(spacing: 18 * scale) {
                    Image(systemName: Self.names[i].1).font(.system(size: 80 * scale, weight: .bold))
                    Text(say(Self.names[i].0)).font(.system(size: 34 * scale, weight: .black, design: .rounded))
                    if points.indices.contains(i) { Text("\(points[i])").font(.system(size: 28 * scale, weight: .heavy, design: .rounded)).opacity(0.75) }
                }
                .foregroundStyle(on ? ShowLook.ink : .white.opacity(0.45))
                .frame(maxWidth: .infinity).frame(height: (on ? 330 : 270) * scale)
                .background(on ? ShowLook.answers[i] : ShowLook.panel, in: RoundedRectangle(cornerRadius: 44 * scale, style: .continuous))
                .overlay { if i == layer { RoundedRectangle(cornerRadius: 44 * scale, style: .continuous).strokeBorder(.white, lineWidth: 6 * scale) } }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: layer)
    }
}

/// Bars that dance while the passage plays: they follow nothing but the clock, so they give no clue.
struct BlindWave: View {
    var playing: Bool
    var scale: CGFloat
    var body: some View {
        TimelineView(.periodic(from: .now, by: playing ? 1 / 20 : 3600)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: 14 * scale) {
                ForEach(0..<24, id: \.self) { i in
                    let h = 0.25 + 0.75 * abs(sin(t * 2.3 + Double(i) * 0.7) * cos(t * 1.1 + Double(i) * 0.33))
                    Capsule().fill(ShowLook.answers[i % 4]).frame(width: 26 * scale, height: 260 * scale * (playing ? h : 0.2))
                }
            }
            .frame(height: 270 * scale)
        }
    }
}

struct BlindChoices: View {
    var choices: [ShowChoice]
    var correct: Int?
    var scale: CGFloat
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 22 * scale), GridItem(.flexible())], spacing: 22 * scale) {
            ForEach(choices) { c in
                let color = ShowLook.answers[c.id % 4]
                HStack(spacing: 22 * scale) {
                    Text(ShowLook.letters[c.id % 4]).font(.system(size: 44 * scale, weight: .black, design: .rounded)).foregroundStyle(color)
                        .frame(width: 78 * scale, height: 78 * scale).background(ShowLook.ink, in: .circle)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(c.title).font(.system(size: 38 * scale, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                        if let d = c.detail { Text(d).font(.system(size: 25 * scale, weight: .bold)).opacity(0.7).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    if correct == c.id { Image(systemName: "checkmark").font(.system(size: 44 * scale, weight: .black)) }
                }
                .foregroundStyle(ShowLook.ink)
                .padding(18 * scale)
                .background(color, in: RoundedRectangle(cornerRadius: 34 * scale, style: .continuous))
                .opacity(correct == nil || correct == c.id ? 1 : 0.28)
            }
        }
    }
}

struct BlindRevealStage: View {
    var s: ShowState
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        if let b = s.blind {
            HStack(spacing: 70 * scale) {
                VStack(alignment: .leading, spacing: 24 * scale) {
                    HStack(spacing: 36 * scale) {
                        Group { if let art = model.artwork { art.resizable().scaledToFill() } else { ArtworkPlaceholder(palette: (b.song?.palette ?? []).map(Color.init(hex:))) } }
                            .frame(width: 300 * scale, height: 300 * scale).clipShape(RoundedRectangle(cornerRadius: 40 * scale, style: .continuous))
                        VStack(alignment: .leading, spacing: 8 * scale) {
                            Text(say("C'était")).font(.system(size: 34 * scale, weight: .bold, design: .rounded)).foregroundStyle(ShowLook.gold)
                            Text(b.answer ?? b.song?.title ?? "").font(.system(size: 74 * scale, weight: .black, design: .rounded)).lineLimit(3).minimumScaleFactor(0.5)
                            if let song = b.song { Text(b.kind == .missingWords ? "\(song.title) · \(song.artist)" : song.artist).font(.system(size: 36 * scale, weight: .bold)).opacity(0.8).lineLimit(1) }
                        }
                    }
                    if let c = b.choices { BlindChoices(choices: c, correct: b.correct, scale: scale * 0.86) }
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 18 * scale) {
                    let won = (b.gained ?? [:]).sorted { $0.value > $1.value }
                    Text(won.isEmpty ? say("Personne n'a trouvé") : say("Bien vu !")).font(.system(size: 40 * scale, weight: .black, design: .rounded))
                    ForEach(won.prefix(4), id: \.key) { id, points in
                        if let p = s.player(id) {
                            HStack(spacing: 14 * scale) {
                                ShowFace(p, size: 56 * scale)
                                Text(p.name).lineLimit(1)
                                if let n = b.streaks[id] { Text(say("série \(n)")).font(.system(size: 22 * scale, weight: .bold)).foregroundStyle(ShowLook.gold) }
                                Spacer()
                                Text("+\(points)").foregroundStyle(ShowLook.green).monospacedDigit()
                            }
                            .font(.system(size: 32 * scale, weight: .heavy, design: .rounded))
                        }
                    }
                    Divider().overlay(.white.opacity(0.3))
                    ShowRankingBars(ranks: s.board, top: max(1, s.board.first?.points ?? 1), scale: scale * 0.85, most: 6)
                }
                .padding(32 * scale)
                .frame(width: 560 * scale)
                .background(ShowLook.panel, in: RoundedRectangle(cornerRadius: 44 * scale, style: .continuous))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct BlindSingStage: View {
    var s: ShowState
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        if let b = s.blind, let p = s.player(b.singer) {
            VStack(spacing: 34 * scale) {
                HStack(spacing: 24 * scale) {
                    ShowFace(p, size: 110 * scale)
                    Text(p.name).font(.system(size: 80 * scale, weight: .black, design: .rounded)).foregroundStyle(Color(hex: p.colorHex))
                }
                if s.phase == .singOffer {
                    Text(say("Chante la suite pour doubler tes points ?")).font(.system(size: 60 * scale, weight: .black, design: .rounded)).multilineTextAlignment(.center)
                } else {
                    if let line = b.line { Text("« \(line) »").font(.system(size: 58 * scale, weight: .bold)).opacity(0.75).multilineTextAlignment(.center) }
                    if let e = b.expected {
                        Text(e).font(.system(size: 78 * scale, weight: .black, design: .rounded)).foregroundStyle(b.doubled == true ? ShowLook.green : ShowLook.wrong).multilineTextAlignment(.center)
                        Text(b.doubled == true ? say("Points doublés !") : say("Pas tout à fait : les points restent.")).font(.system(size: 44 * scale, weight: .bold, design: .rounded))
                    } else {
                        Text(b.words?.isEmpty == false ? b.words!.joined(separator: " ") : say("Et ensuite ?")).font(.system(size: 78 * scale, weight: .black, design: .rounded)).foregroundStyle(ShowLook.gold).multilineTextAlignment(.center)
                    }
                }
                if let end = s.timerEndsAt { ShowClock(end: end, clockOffset: model.clockOffset, size: 100 * scale).foregroundStyle(ShowLook.gold) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: Results

/// Three steps that rise one after the other, then everyone else.
struct ShowPodium: View {
    var s: ShowState
    var title: String
    var final: Bool
    var clockOffset: TimeInterval
    var scale: CGFloat

    var body: some View {
        let board = final && s.evening != nil ? s.evening!.board : s.board
        let colors = board.filter { $0.place == 1 }.map { Color(hex: $0.colorHex) } + [ShowLook.gold]
        ZStack {
            if final, board.first?.points ?? 0 > 0 {
                QuizCelebration(start: s.phaseStartedAt, clockOffset: clockOffset, colors: colors, scale: scale)
                    .padding(.horizontal, -140 * scale).padding(.vertical, -80 * scale)
                ScoreShowEffects(start: s.phaseStartedAt.addingTimeInterval(2.2), clockOffset: clockOffset, key: s.gameID, tier: .fireworks, colors: colors, confetti: true, scale: scale, focus: UnitPoint(x: 0.5, y: 0.35))
                    .padding(.horizontal, -140 * scale).padding(.vertical, -80 * scale)
            }
            SettlingTimeline(until: s.phaseStartedAt.addingTimeInterval(4 - clockOffset), rest: 30) { date in
                let age = date.addingTimeInterval(clockOffset).timeIntervalSince(s.phaseStartedAt)
                VStack(spacing: 26 * scale) {
                    VStack(spacing: 4 * scale) {
                        Text(title).font(.system(size: 44 * scale, weight: .black, design: .rounded)).foregroundStyle(ShowLook.gold)
                        Text(headline(board)).font(.system(size: 78 * scale, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5).opacity(ScoreShow.appear(age, at: 2.2))
                    }
                    .padding(.horizontal, 60 * scale).padding(.vertical, 18 * scale)
                    .background(ShowLook.ink.opacity(final ? 0.72 : 0), in: RoundedRectangle(cornerRadius: 48 * scale, style: .continuous))
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom, spacing: 26 * scale) {
                        if s.segment == .solo, !final, let r = s.ranking.first {
                            step(r, height: 380, age: age, at: 0.4)
                        } else {
                            ForEach(order(board), id: \.id) { r in
                                step(r, height: [380, 290, 220][min(2, r.place - 1)], age: age, at: [1.6, 0.9, 0.3][min(2, r.place - 1)])
                            }
                        }
                    }
                    if board.count > 3 {
                        ShowRankingBars(ranks: Array(board.dropFirst(3)), top: max(1, board[0].points), scale: scale * 0.7, most: 4).frame(width: 900 * scale).opacity(ScoreShow.appear(age, at: 2.4))
                    }
                    if s.segment == .relay, let r = s.relay, !final || s.kind == .relay {
                        Label(say("Plus longue chaîne : \(r.bestChain)"), systemImage: "link").font(.system(size: 34 * scale, weight: .heavy, design: .rounded)).foregroundStyle(ShowLook.gold)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func headline(_ board: [ShowRank]) -> String {
        let first = board.filter { $0.place == 1 }
        guard let win = first.first, win.points > 0 else { return say("Partie terminée") }
        if s.segment == .solo, !final { return s.ranking.first?.name ?? "" }
        return first.count > 1 ? say("Égalité !") : say("\(say(win.name)) : victoire !")
    }

    /// Second, first, third, as on a real podium.
    private func order(_ b: [ShowRank]) -> [ShowRank] {
        let t = Array(b.prefix(3))
        return t.count == 3 ? [t[1], t[0], t[2]] : t.count == 2 ? [t[1], t[0]] : t
    }

    private func step(_ r: ShowRank, height: CGFloat, age: Double, at: Double) -> some View {
        let k = ScoreShow.easeOut((age - at) / 0.7)
        let c = Color(hex: r.colorHex)
        return VStack(spacing: 14 * scale) {
            if let p = s.player(r.id) { ShowFace(p, size: 110 * scale) } else {
                HStack(spacing: -14 * scale) { ForEach(s.members(r.id).prefix(4)) { ShowFace($0, size: 74 * scale) } }
            }
            Text(say(r.name)).font(.system(size: 36 * scale, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
            VStack(spacing: 4 * scale) {
                Text("\(r.place)").font(.system(size: 100 * scale, weight: .black, design: .rounded))
                Text("\(Int(Double(r.points) * k))").font(.system(size: 42 * scale, weight: .heavy, design: .rounded)).monospacedDigit()
            }
            .foregroundStyle(ShowLook.ink)
            .frame(width: 380 * scale, height: max(1, height * scale * k), alignment: .center)
            .background(c, in: UnevenRoundedRectangle(topLeadingRadius: 40 * scale, topTrailingRadius: 40 * scale, style: .continuous))
            .clipped()
        }
        .opacity(ScoreShow.appear(age, at: at))
    }
}

/// Between two segments: the common board on the left, the evening's programme on the right.
struct ShowProgrammeStage: View {
    var s: ShowState
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        if let e = s.evening {
            HStack(alignment: .top, spacing: 60 * scale) {
                VStack(alignment: .leading, spacing: 26 * scale) {
                    Text(say("Le tableau")).font(.system(size: 60 * scale, weight: .black, design: .rounded))
                    ForEach(e.board) { r in
                        HStack(spacing: 20 * scale) {
                            Text("\(r.place)").font(.system(size: 56 * scale, weight: .black, design: .rounded)).frame(width: 60 * scale)
                            VStack(alignment: .leading, spacing: 6 * scale) {
                                Text(say(r.name)).font(.system(size: 40 * scale, weight: .black, design: .rounded)).lineLimit(1)
                                HStack(spacing: -8 * scale) { ForEach(s.members(r.id).prefix(8)) { ShowFace($0, size: 42 * scale) } }
                            }
                            Spacer()
                            if let g = e.gained[r.id], g > 0 { Text("+\(g)").font(.system(size: 36 * scale, weight: .black, design: .rounded)).opacity(0.65) }
                            Text("\(r.points)").font(.system(size: 76 * scale, weight: .black, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                        }
                        .foregroundStyle(ShowLook.ink)
                        .padding(.horizontal, 28 * scale).padding(.vertical, 18 * scale)
                        .background(Color(hex: r.colorHex), in: RoundedRectangle(cornerRadius: 36 * scale, style: .continuous))
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 14 * scale) {
                    HStack {
                        Text(say("À suivre")).font(.system(size: 44 * scale, weight: .black, design: .rounded))
                        Spacer()
                        if let end = s.timerEndsAt { ShowClock(end: end, clockOffset: model.clockOffset, size: 60 * scale).foregroundStyle(ShowLook.gold) }
                    }
                    let from = max(0, min(e.index - 1, e.segments.count - 7))
                    ForEach(Array(e.segments.enumerated()).filter { $0.offset >= from }.prefix(7), id: \.element.id) { i, seg in
                        let now = i == e.index
                        HStack(spacing: 18 * scale) {
                            Image(systemName: seg.done ? "checkmark" : seg.kind.symbol).font(.system(size: 28 * scale, weight: .bold)).foregroundStyle(ShowLook.ink)
                                .frame(width: 60 * scale, height: 60 * scale).background(seg.kind.color, in: .circle)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(seg.kind.title).font(.system(size: (now ? 38 : 30) * scale, weight: .black, design: .rounded))
                                if let t = s.team(seg.teamID) { Text(say(t.name)).font(.system(size: 22 * scale, weight: .bold)).foregroundStyle(Color(hex: t.colorHex)) }
                            }
                            Spacer()
                            if seg.finale { Text("×2").font(.system(size: 34 * scale, weight: .black, design: .rounded)).foregroundStyle(ShowLook.gold) }
                        }
                        .padding(14 * scale)
                        .background(now ? seg.kind.color.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 30 * scale, style: .continuous))
                        .opacity(seg.done ? 0.4 : 1)
                    }
                }
                .padding(34 * scale)
                .frame(width: 620 * scale)
                .background(ShowLook.panel, in: RoundedRectangle(cornerRadius: 48 * scale, style: .continuous))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct ShowCeremony: View {
    var s: ShowState
    var clockOffset: TimeInterval
    var scale: CGFloat

    var body: some View {
        SettlingTimeline(until: s.phaseStartedAt.addingTimeInterval(6 - clockOffset), rest: 30) { date in
            let age = date.addingTimeInterval(clockOffset).timeIntervalSince(s.phaseStartedAt)
            VStack(spacing: 60 * scale) {
                Text(say("Les trophées de la soirée")).font(.system(size: 80 * scale, weight: .black, design: .rounded))
                HStack(spacing: 36 * scale) {
                    ForEach(Array((s.evening?.trophies ?? []).enumerated()), id: \.element.id) { i, t in
                        VStack(spacing: 18 * scale) {
                            Image(systemName: t.symbol).font(.system(size: 90 * scale, weight: .bold))
                            Text(t.title).font(.system(size: 34 * scale, weight: .black, design: .rounded))
                            Text(t.name.isEmpty ? say("Toute la salle") : t.name).font(.system(size: 58 * scale, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                            Text(t.detail).font(.system(size: 30 * scale, weight: .bold))
                        }
                        .foregroundStyle(ShowLook.ink)
                        .padding(30 * scale)
                        .frame(width: 470 * scale, height: 480 * scale)
                        .background(Color(hex: t.colorHex), in: RoundedRectangle(cornerRadius: 60 * scale, style: .continuous))
                        .scaleEffect(0.5 + 0.5 * ScoreShow.pop(age, at: 0.6 + Double(i) * 1.3))
                        .opacity(ScoreShow.appear(age, at: 0.6 + Double(i) * 1.3))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
