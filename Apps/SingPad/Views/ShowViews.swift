import SingClient
import SingCore
import SingDesign
import SwiftUI

extension PadModel {
    /// The show players this device holds; several when it is passed from hand to hand.
    func myShowPlayers(_ s: ShowState) -> [ShowPlayer] {
        guard let pad = saved?.padID else { return [] }
        return s.players.filter { $0.padID == pad }
    }

    /// Takes this singer's place by itself, and turns the mic on for games that are sung.
    func followShow(_ s: ShowState) {
        if s.phase == .lobby || s.phase == .scoreboard, let me = currentSingerID, let p = s.players.first(where: { $0.singerID == me }), p.padID == nil { send(.showJoin(.init(playerID: p.id))) }
        guard s.kind != .blind, s.phase != .gameOver, !myShowPlayers(s).isEmpty, !phoneMicOn, showMicFor != s.gameID else { return }
        showMicFor = s.gameID
        quizTurnedMicOn = true
        togglePhoneMic()
    }

    func showStage(_ s: ShowState?) -> TVStageModel {
        let st = state
        var m = TVStageModel(nowPlaying: st.nowPlaying, lyrics: lyrics, upNext: nil, settings: st.settings.tv, artwork: nil, joinURL: st.joinURL ?? "", guestCode: "",
                             preparingProgress: nil, countdownEnd: nil, duration: Double(st.nowPlaying.entry?.song.durationMs ?? 0) / 1000, queuePreview: [])
        m.mode = .show
        m.show = s
        m.showSettings = st.settings.show
        m.showResumable = st.showResumable == true
        m.showScores = { [weak self] in self?.showScores }
        m.clockOffset = clockOffset
        m.settings.showJoinQR = false
        m.settings.showPitchGuide = false
        return m
    }

    var macNow: Date { Date.now.addingTimeInterval(clockOffset) }
}

struct ShowRoot: View {
    @Environment(PadModel.self) private var model
    @State private var pickingSinger = false
    @State private var showingSettings = false
    @State private var homeAfter: String?
    @State private var library: ShowLibrary?
    @State private var art: [SongID: Image] = [:]

    var body: some View {
        NavigationStack {
            ZStack {
                QuizBackdrop(dim: 0.25, spotlights: false)
                content
            }
            .foregroundStyle(.white)
            .navigationTitle(say("Le Grand Show"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ModeMenu() }
                ToolbarItem(placement: .topBarTrailing) { Button { showingSettings = true } label: { Label(say("Réglages"), systemImage: "gearshape") } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { pickingSinger = true } label: {
                        if let s = model.currentSinger { SingerChip(s) } else { Label(say("Qui joue ?"), systemImage: "person.crop.circle.badge.plus") }
                    }
                }
            }
            .sheet(isPresented: $pickingSinger) { SingerPicker() }
            .sheet(isPresented: $showingSettings) {
                NavigationStack { PadSettingsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { showingSettings = false } } } }
            }
        }
        .overlay { if let s = model.state.show { RelayTakeover(s: s) } }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    @ViewBuilder private var content: some View {
        if let s = model.state.show, !s.suspended, !(s.phase == .gameOver && homeAfter == s.gameID) {
            VStack(spacing: 12) {
                Group {
                    switch s.phase {
                    case .lobby: ShowPadLobby(s: s)
                    case .question, .buzzed, .singOffer: BlindPad(s: s)
                    default: stage(s)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if s.phase == .gameOver {
                    Button(say("Rejouer")) { homeAfter = s.gameID }.buttonStyle(.glassProminent).controlSize(.large)
                } else {
                    if s.phase == .singing { ShowMine(s: s) }
                    if model.isHost { ShowHostPanel(s: s, programme: s.phase == .scoreboard, send: model.send).frame(maxHeight: s.phase == .scoreboard ? 340 : nil) }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 14)
        } else {
            ScrollView {
                ShowSetupForm(singers: model.state.singers, me: model.currentSingerID, pad: model.saved?.padID, settings: model.state.settings.show, library: library,
                              resumable: model.state.showResumable == true, enabled: model.canControlLive,
                              search: { q in var f = SearchFilters(); f.readyOnly = true; return ((try? await model.client?.search(q, filters: f))?.songs) ?? [] }, send: model.send)
                    .padding(24)
            }
            .task { library = try? await model.client?.showLibrary() }
        }
    }

    private func stage(_ s: ShowState) -> some View {
        let id = s.song?.id ?? s.blind?.song?.id
        var m = model.showStage(s)
        m.artwork = id.flatMap { art[$0] }
        return TVStageView(model: m) { model.position }
            .clipShape(RoundedRectangle(cornerRadius: 28))
            .task(id: id) { if let id, art[id] == nil, let ui = await model.artwork(id) { art[id] = Image(uiImage: ui) } }
    }
}

/// "À toi dans 3, 2, 1": the whole device takes the player's colour, over anything else.
struct RelayTakeover: View {
    @Environment(PadModel.self) private var model
    var s: ShowState

    var body: some View {
        if s.phase == .singing, !s.paused, let next = s.relay?.next, next.kind == "solo", let p = s.player(next.playerIDs.first), p.padID == model.saved?.padID {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let left = Double(next.startMs) / 1000 - model.position
                if left > -0.4, left <= model.state.settings.show.relayAnnounceSeconds + 0.05 {
                    let handed = model.myShowPlayers(s).count > 1 || s.sharedMic
                    VStack(spacing: 10) {
                        if handed { Text(say("Passez le micro à")).font(.system(size: 34, weight: .bold, design: .rounded)) }
                        Text(left > 0 ? (handed ? p.name : say("À toi, \(p.name)")) : say("Chante !")).font(.system(size: 76, weight: .black, design: .rounded)).multilineTextAlignment(.center)
                        if left > 0 { Text("\(Int(left.rounded(.up)))").font(.system(size: 300, weight: .black, design: .rounded)).monospacedDigit().contentTransition(.numericText(countsDown: true)) }
                    }
                    .foregroundStyle(ShowLook.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(hex: p.colorHex))
                    .ignoresSafeArea()
                }
            }
            .sensoryFeedback(.warning, trigger: next.index)
        }
    }
}

/// This device's own place while a song is on.
struct ShowMine: View {
    @Environment(PadModel.self) private var model
    var s: ShowState

    var body: some View {
        let mine = model.myShowPlayers(s)
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let ranks = model.showScores?.ranking ?? s.ranking
            HStack(spacing: 14) {
                if mine.isEmpty { Text(say("Vous regardez")).opacity(0.7) }
                ForEach(mine) { p in
                    HStack(spacing: 10) {
                        ShowFace(p, size: 40)
                        Text(p.name).fontWeight(.black)
                        if s.segment == .battle, let r = ranks.first(where: { $0.id == p.id }) {
                            Text(r.place == 1 ? say("1er sur \(ranks.count)") : say("\(r.place)e sur \(ranks.count)")).fontWeight(.bold)
                            Text(r.points.formatted()).monospacedDigit().fontWeight(.black)
                        } else if s.battle?.silent.contains(p.id) == true || s.micless.contains(p.id) {
                            Label(say("Sans micro"), systemImage: "mic.slash.fill")
                        } else if s.relay?.current?.playerIDs.contains(p.id) == true {
                            Text(say("Chante !")).fontWeight(.black)
                        }
                    }
                    .foregroundStyle(ShowLook.ink).padding(.trailing, 18).padding(6)
                    .background(Color(hex: p.colorHex), in: .capsule)
                }
                Spacer()
                Button { model.togglePhoneMic() } label: { Label(model.phoneMicOn ? say("Micro allumé") : say("Allumer mon micro"), systemImage: model.phoneMicOn ? "mic.fill" : "mic.slash") }.buttonStyle(.glass)
            }
            .font(.title3)
        }
    }
}

struct ShowPadLobby: View {
    @Environment(PadModel.self) private var model
    var s: ShowState

    var body: some View {
        let mine = model.myShowPlayers(s)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Label(s.kind.title, systemImage: s.kind.symbol).font(.system(size: 40, weight: .black, design: .rounded)).foregroundStyle(s.kind.color)
                    Spacer()
                    if let end = s.timerEndsAt {
                        TimelineView(.periodic(from: .now, by: 0.5)) { _ in Text("\(max(0, Int(end.timeIntervalSince(model.macNow).rounded(.up))))").font(.system(size: 52, weight: .black, design: .rounded)).monospacedDigit() }
                    }
                }
                if mine.isEmpty {
                    HStack {
                        Text(say("Touchez votre nom pour prendre votre place")).font(.title3.bold())
                        if let me = model.currentSinger, !s.players.contains(where: { $0.singerID == me.id }) {
                            Button(say("Je joue aussi")) { model.send(.showJoin(.init(singerID: me.id))) }.buttonStyle(.glassProminent)
                        }
                    }
                }
                ForEach(s.teams.isEmpty ? [nil] : s.teams.map(Optional.some), id: \.?.id) { t in
                    VStack(alignment: .leading, spacing: 10) {
                        if let t { Text(say(t.name)).font(.title2.weight(.black)) }
                        FlowRow(spacing: 10, lineSpacing: 10, leading: true) {
                            ForEach(t.map { s.members($0.id) } ?? s.players) { p in
                                let me = p.padID == model.saved?.padID
                                Button { tap(p, mine: me) } label: {
                                    HStack(spacing: 8) {
                                        ShowFace(p, size: 40)
                                        Text(p.name).fontWeight(.heavy)
                                        if s.kind != .blind { Image(systemName: s.micless.contains(p.id) ? "mic.slash" : "mic.fill") }
                                        if me { Image(systemName: "checkmark") } else if p.padID == nil { Text(say("libre")).font(.caption.bold()).opacity(0.7) }
                                    }
                                    .foregroundStyle(.white).padding(6).padding(.trailing, 12).background(ShowLook.ink.opacity(me ? 1 : 0.7), in: .capsule)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .foregroundStyle(ShowLook.ink)
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .background(t.map { Color(hex: $0.colorHex) } ?? s.kind.color, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                }
                if !s.teams.isEmpty, !mine.isEmpty { Text(say("Touchez encore votre nom pour changer d'équipe.")).font(.callout).opacity(0.8) }
            }
            .padding(.vertical, 12)
        }
    }

    private func tap(_ p: ShowPlayer, mine: Bool) {
        guard mine else { model.send(.showJoin(.init(playerID: p.id))); return }
        guard let i = s.teams.firstIndex(where: { $0.id == p.teamID }) else { return }
        model.send(.showTeam(.init(playerID: p.id, teamID: s.teams[(i + 1) % s.teams.count].id)))
    }
}

/// Answering a blind test: four blocks, or one big button.
struct BlindPad: View {
    @Environment(PadModel.self) private var model
    var s: ShowState
    /// My answer to this question, kept here until the reveal: the Mac only says who answered.
    @State private var chosen: [String: Int] = [:]
    @State private var question = -1

    var body: some View {
        let b = s.blind ?? ShowBlindState(index: 0, total: 1, kind: .riff, mode: .choices, value: 0)
        let mine = model.myShowPlayers(s)
        let me = mine.first { !b.answered.contains($0.id) && !b.lockedOut.contains($0.id) } ?? mine.first
        VStack(spacing: 18) {
            HStack(spacing: 14) {
                Label(b.kind.title, systemImage: b.kind.symbol).font(.title.weight(.black)).foregroundStyle(ShowLook.violet)
                Text("\(b.index + 1) / \(b.total)").font(.title3.bold()).opacity(0.7)
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    Text("\(s.blindValue(at: model.macNow, settings: model.state.settings.show))").font(.system(size: 54, weight: .black, design: .rounded)).monospacedDigit().foregroundStyle(ShowLook.gold)
                }
            }
            if let layer = b.layer, s.phase != .singOffer {
                HStack(spacing: 10) {
                    ForEach(0..<4, id: \.self) { i in
                        Text(say(["Batterie", "Basse", "Instruments", "Voix"][i])).font(.headline.weight(.black)).foregroundStyle(i <= layer ? ShowLook.ink : .white.opacity(0.5))
                            .frame(maxWidth: .infinity).padding(.vertical, 12).background(i <= layer ? ShowLook.answers[i] : ShowLook.panel, in: .capsule)
                    }
                }
            }
            if let line = b.line, s.phase != .singOffer { Text(line).font(.system(size: 38, weight: .black, design: .rounded)).multilineTextAlignment(.center) }
            if s.phase == .singOffer {
                offer(b)
            } else if mine.isEmpty {
                Spacer()
                Text(say("Vous regardez")).font(.title2)
                Button(say("Je joue aussi")) { model.send(.showJoin(.init(singerID: model.currentSingerID))) }.buttonStyle(.glassProminent).controlSize(.large).disabled(model.currentSingerID == nil)
                Spacer()
            } else if s.phase == .buzzed {
                if let p = mine.first(where: { $0.id == b.buzzed }) {
                    Text(b.aloud ? say("Dis-le à voix haute !") : say("Ta réponse ?")).font(.system(size: 44, weight: .black, design: .rounded)).foregroundStyle(Color(hex: p.colorHex))
                    if !b.aloud { choices(b, p) } else { Spacer() }
                } else {
                    Spacer()
                    Text(say("\(s.player(b.buzzed)?.name ?? "") a buzzé")).font(.system(size: 44, weight: .black, design: .rounded))
                    Spacer()
                }
            } else if b.mode == .buzzer {
                buzzers(b, mine)
            } else if let me {
                if mine.count > 1 { Text(say("Réponse de \(me.name)")).font(.title2.weight(.black)).foregroundStyle(Color(hex: me.colorHex)) }
                choices(b, me)
            }
        }
        .onChange(of: b.index, initial: true) { _, i in if i != question { question = i; chosen = [:] } }
    }

    private func choices(_ b: ShowBlindState, _ p: ShowPlayer) -> some View {
        let done = s.phase == .question && b.answered.contains(p.id)
        let all = b.choices ?? []
        return VStack(spacing: 16) {
            ForEach(Array(stride(from: 0, to: all.count, by: 2)), id: \.self) { row in
                HStack(spacing: 16) { ForEach(all[row..<min(row + 2, all.count)]) { c in block(c, b, p, done: done) } }
            }
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: chosen)
    }

    private func block(_ c: ShowChoice, _ b: ShowBlindState, _ p: ShowPlayer, done: Bool) -> some View {
                let mine = chosen[p.id] == c.id
                return Button {
                    chosen[p.id] = c.id
                    model.send(.showAnswer(.init(choice: c.id, playerID: p.id, index: b.index)))
                } label: {
                    VStack(spacing: 6) {
                        Text(c.title).font(.system(size: 28, weight: .black, design: .rounded)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                        if let d = c.detail { Text(d).font(.headline).opacity(0.7).lineLimit(1) }
                    }
                    .foregroundStyle(ShowLook.ink)
                    .frame(maxWidth: .infinity, minHeight: 100, maxHeight: .infinity).padding(12)
                    .background(ShowLook.answers[c.id % 4], in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .overlay { if mine { RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(.white, lineWidth: 6) } }
                    .opacity(done && !mine ? 0.3 : 1)
                }
                .buttonStyle(.plain).disabled(done)
    }

    private func buzzers(_ b: ShowBlindState, _ mine: [ShowPlayer]) -> some View {
        HStack(spacing: 24) {
            ForEach(mine) { p in
                let out = b.lockedOut.contains(p.id)
                Circle().fill(out ? .gray.opacity(0.4) : Color(hex: p.colorHex))
                    .overlay {
                        VStack {
                            Text(out ? say("Raté") : say("Buzz !")).font(.system(size: 60, weight: .black, design: .rounded))
                            if mine.count > 1 { Text(p.name).font(.title2.bold()) }
                        }
                        .foregroundStyle(ShowLook.ink)
                    }
                    .frame(maxWidth: 380, maxHeight: 380)
                    // On the way down, not when the finger lifts: every millisecond counts.
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                        guard !out, buzzedAt != b.index * 100 + b.lockedOut.count else { return }
                        buzzedAt = b.index * 100 + b.lockedOut.count
                        model.send(.showBuzz(.init(at: model.macNow.timeIntervalSince1970 * 1000, playerID: p.id, index: b.index)))
                    })
                    .accessibilityAddTraits(.isButton).accessibilityLabel(say("Buzz !"))
                    .accessibilityAction { model.send(.showBuzz(.init(at: model.macNow.timeIntervalSince1970 * 1000, playerID: p.id, index: b.index))) }
            }
        }
        .frame(maxHeight: .infinity)
        .sensoryFeedback(.impact(weight: .heavy), trigger: buzzedAt)
    }

    @State private var buzzedAt = -1

    @ViewBuilder private func offer(_ b: ShowBlindState) -> some View {
        Spacer()
        if let p = model.myShowPlayers(s).first(where: { $0.id == b.singer }) {
            Text(say("Chante la suite pour doubler tes points ?")).font(.system(size: 44, weight: .black, design: .rounded)).multilineTextAlignment(.center)
            HStack(spacing: 20) {
                Button { model.send(.showSing(.init(yes: false, playerID: p.id))) } label: { Text(say("Je garde mes points")).font(.title2.bold()).padding(12) }.buttonStyle(.glass)
                Button { if !model.phoneMicOn { model.togglePhoneMic() }; model.send(.showSing(.init(yes: true, playerID: p.id))) } label: { Label(say("Je chante"), systemImage: "music.mic").font(.title2.weight(.black)).padding(12) }
                    .buttonStyle(.glassProminent).tint(ShowLook.green)
            }
        } else {
            Text(say("\(s.player(b.singer)?.name ?? "") peut doubler ses points")).font(.title.weight(.black))
        }
        Spacer()
    }
}
