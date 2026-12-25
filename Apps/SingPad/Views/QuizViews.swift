import SingClient
import SingCore
import SingDesign
import SwiftUI

// MARK: Model helpers

extension PadModel {
    var canControlLive: Bool { isHost || state.settings.privacy.guestsControlLive }

    /// The quiz players this tablet answers for.
    func myQuizPlayers(_ q: QuizState) -> [String] {
        guard let pad = saved?.padID else { return [] }
        return q.players.filter { $0.padID == pad }.map(\.id)
    }

    /// The player this tablet answers for right now, if it is their turn.
    func answering(_ q: QuizState) -> String? {
        let mine = myQuizPlayers(q)
        return q.currentPlayerIDs.first { mine.contains($0) }
    }

    func quizStage(_ q: QuizState?) -> TVStageModel {
        let s = state
        var m = TVStageModel(nowPlaying: s.nowPlaying, lyrics: nil, upNext: nil, settings: s.settings.tv, artwork: nil,
                             joinURL: s.joinURL ?? "", guestCode: "", preparingProgress: nil, countdownEnd: nil, duration: 0, queuePreview: [])
        m.mode = .quiz
        m.quiz = q
        m.quizSettings = s.settings.quiz
        m.quizResumable = s.quizResumable == true
        m.clockOffset = clockOffset
        m.settings.showJoinQR = false
        return m
    }
}

// MARK: Mode

/// Karaoke or quiz, in the top bar of every screen.
struct ModeMenu: View {
    @Environment(PadModel.self) private var model

    var body: some View {
        let current = model.state.effectiveMode ?? .karaoke
        Menu {
            ForEach(AppMode.allCases, id: \.self) { m in
                Button { model.send(.setMode(m)) } label: { Label(m.title, systemImage: m.symbol) }
                    .disabled(m == current || !model.canControlLive)
            }
        } label: {
            Label(current.title, systemImage: current.symbol).labelStyle(.titleAndIcon)
        }
        .accessibilityLabel(say("Mode : \(current.title)"))
    }
}

/// Shown on every tablet until someone picks a mode.
struct ModePickerScreen: View {
    @Environment(PadModel.self) private var model

    var body: some View {
        ZStack {
            QuizBackdrop(dim: 0.2)
            VStack(spacing: 36) {
                Text(say("Ce soir, on joue à quoi ?")).font(.system(size: 40, weight: .heavy, design: .rounded))
                HStack(spacing: 28) {
                    card(.karaoke, subtitle: say("Toute la bibliothèque, paroles synchronisées"))
                    card(.quiz, subtitle: say("Chantez la suite : le quiz des paroles"))
                    card(.show, subtitle: say("Relais, battle, blind test : la soirée en équipes"))
                }
                Text(model.canControlLive ? say("Le premier choix s'applique à tous les écrans.") : say("L'hôte choisit le mode."))
                    .font(.callout).opacity(0.7)
            }
            .padding(40)
        }
        .foregroundStyle(.white)
    }

    private func card(_ m: AppMode, subtitle: String) -> some View {
        Button { model.send(.setMode(m)) } label: {
            VStack(spacing: 16) {
                Image(systemName: m.symbol).font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(m == .quiz ? QuizLook.gold : .white)
                if m == .quiz { QuizWordmark(size: 44) } else {
                    Text(m.title).font(.system(size: 40, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                }
                Text(subtitle).font(.callout).opacity(0.75).multilineTextAlignment(.center)
            }
            .frame(maxWidth: 360, minHeight: 280)
            .padding(24)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 36))
        .disabled(!model.canControlLive)
    }
}

// MARK: Root

struct QuizRoot: View {
    @Environment(PadModel.self) private var model
    @State private var homeAfterGame: String?
    @State private var endShown: String?
    @State private var pickingSinger = false
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            ZStack {
                QuizBackdrop(dim: 0.25, spotlights: model.state.settings.quiz.spotlights)
                content
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
            }
            .foregroundStyle(.white)
            .navigationTitle(say("La Suite !"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ModeMenu() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingSettings = true } label: { Label(say("Réglages"), systemImage: "gearshape") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { pickingSinger = true } label: {
                        if let s = model.currentSinger { SingerChip(s) } else { Label(say("Qui joue ?"), systemImage: "person.crop.circle.badge.plus") }
                    }
                }
            }
            .sheet(isPresented: $pickingSinger) { SingerPicker() }
            .sheet(isPresented: $showingSettings) {
                NavigationStack {
                    PadSettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { showingSettings = false } } }
                }
            }
        }
        .overlay { celebration }
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: model.state.quiz?.phase)
    }

    /// Wins and the final score take the whole screen, as on the TV.
    @ViewBuilder private var celebration: some View {
        if let q = model.state.quiz, !q.suspended, q.phase == .outcome || (q.phase == .gameOver && homeAfterGame != q.gameID && endShown != q.gameID) {
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                let age = tl.date.addingTimeInterval(model.clockOffset).timeIntervalSince(q.phaseStartedAt)
                if q.phase == .outcome || age < 9 {
                    TVStageView(model: model.quizStage(q)) { q.clock?.position(at: .now.addingTimeInterval(model.clockOffset)) ?? 0 }
                        .ignoresSafeArea()
                        .onTapGesture { if q.phase == .gameOver { endShown = q.gameID } }
                        .transition(.opacity.combined(with: .scale(scale: 1.04)))
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let q = model.state.quiz, !q.suspended, q.phase != .suspended {
            if q.phase == .gameOver {
                if homeAfterGame == q.gameID {
                    QuizHome()
                } else {
                    QuizPostGame(q: q) { homeAfterGame = q.gameID }
                }
            } else if let iso = model.myQuizPlayers(q).first(where: q.isIsolated), !model.myQuizPlayers(q).contains(where: q.currentPlayerIDs.contains) {
                QuizIsolatedScreen(q: q, playerID: iso)
            } else if let me = model.answering(q) {
                QuizPupitre(q: q, playerID: me)
            } else {
                QuizSpectator(q: q)
            }
        } else {
            QuizHome()
        }
    }
}

// MARK: Home

struct QuizHome: View {
    @Environment(PadModel.self) private var model
    @State private var format: QuizFormat = .match
    @State private var picked: [SingerID] = []
    @State private var team = false
    @State private var strictness: QuizStrictness?
    @State private var timer: Double = 0
    @State private var finale = true
    @State private var rounds = 8
    @State private var song: SongSummary?
    @State private var query = ""
    @State private var results: [SongSummary] = []
    @State private var stats: QuizStats?

    private var maxPlayers: Int {
        switch format {
        case .match, .duel: 2
        case .ensemble: 8
        case .parcours, .entrainement: 1
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if model.state.quizResumable == true {
                        HStack {
                            Label(say("Une partie est en pause"), systemImage: "pause.circle.fill").font(.headline)
                            Spacer()
                            Button(say("Reprendre")) { model.send(.quizResume) }.buttonStyle(.glassProminent).disabled(!model.canControlLive)
                        }
                        .padding(16)
                        .glassEffect(.regular.tint(QuizLook.gold.opacity(0.2)), in: RoundedRectangle(cornerRadius: 22))
                    }
                    Text(say("Nouvelle partie")).font(.title.bold())
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                        ForEach(QuizFormat.allCases, id: \.self) { f in formatCard(f) }
                    }
                    players
                    if format == .entrainement { songPicker }
                }
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    options
                    Button { start() } label: {
                        Label(say("Commencer"), systemImage: "play.fill").font(.title2.bold()).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(QuizLook.gold)
                    .disabled(!canStart)
                    if model.canControlLive, !canStart {
                        Text(format == .match ? say("Choisissez le tenant du titre et un challenger.") : format == .duel ? say("Choisissez deux joueurs.") : say("Choisissez au moins un joueur à gauche."))
                            .font(.callout.bold()).foregroundStyle(QuizLook.gold)
                    }
                    if !model.canControlLive {
                        Text(say("Seul un hôte peut lancer une partie.")).font(.caption).opacity(0.7)
                    }
                    QuizStatsCard(stats: stats)
                }
                .padding(.vertical, 12)
            }
            .frame(width: 360)
        }
        .onChange(of: model.currentSingerID) { _, me in
            if let me, picked.isEmpty { picked = [me] }
        }
        .onAppear {
            // A new game starts from the quiz settings, "no limit" included.
            let d = model.state.settings.quiz
            timer = d.answerSeconds
            finale = d.finale
            rounds = min(20, max(3, d.partyRounds))
        }
        .task {
            stats = try? await model.client?.quizStats()
            // The match starts from the title holder; the challenger is added next.
            if picked.isEmpty || picked == [model.currentSingerID].compactMap({ $0 }) {
                let holder = (stats?.holderSingerIDs ?? []).filter { id in model.state.singers.contains { $0.id == id } }
                if format == .match, holder.count == 1 {
                    picked = holder
                    if let me = model.currentSingerID, me != holder[0] { picked.append(me) }
                } else if let me = model.currentSingerID, picked.isEmpty {
                    picked = [me]
                }
            }
        }
    }

    private var canStart: Bool {
        model.canControlLive && !picked.isEmpty && ((format != .match && format != .duel) || picked.count == 2)
    }

    private func formatCard(_ f: QuizFormat) -> some View {
        Button { withAnimation(.snappy) { format = f; trim() } } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: f.symbol).font(.title).foregroundStyle(QuizLook.gold)
                Text(f.title).font(.title3.bold())
                Text(f.subtitle).font(.subheadline).opacity(0.75).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .padding(16)
        }
        .buttonStyle(.plain)
        .glassEffect(format == f ? .regular.tint(QuizLook.gold.opacity(0.3)).interactive() : .regular.interactive(), in: RoundedRectangle(cornerRadius: 24))
    }

    private var players: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(format == .match ? say("Le tenant du titre et le challenger") : format == .duel ? say("Les deux joueurs") : (format == .ensemble ? say("Les joueurs") : say("Le joueur"))).font(.headline)
                Spacer()
                Text("\(picked.count)/\(maxPlayers)").opacity(0.7)
            }
            if format == .match {
                Text(holderLine).font(.callout).opacity(0.8)
            }
            FlowRow(spacing: 8, lineSpacing: 8) {
                ForEach(model.state.singers.filter { $0.isGuest != true || $0.id == model.currentSingerID }) { s in
                    let on = picked.contains(s.id)
                    Button { toggle(s.id) } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Color(hex: s.colorHex)).frame(width: 10, height: 10)
                            if let e = s.emoji { Text(e) }
                            Text(s.name).fontWeight(.semibold)
                            if format == .match, stats?.holderSingerIDs?.contains(s.id) == true { Image(systemName: "crown.fill").foregroundStyle(QuizLook.gold) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(on ? .regular.tint(Color(hex: s.colorHex).opacity(0.5)).interactive() : .regular.interactive(), in: .capsule)
                }
            }
            if format == .match || format == .duel || format == .ensemble {
                Text(say("Chaque joueur répond sur sa propre tablette : sur les autres, touchez « C'est moi » une fois la partie lancée."))
                    .font(.caption).opacity(0.7)
            }
        }
    }

    private var songPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(say("Chanson")).font(.headline)
            TextField(say("Chercher une chanson (vide = au hasard)"), text: $query)
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(.primary)
            if let song {
                Label("\(song.title) · \(song.artist)", systemImage: "checkmark.circle.fill").foregroundStyle(QuizLook.gold)
            }
            ForEach(results.prefix(6)) { s in
                Button { self.song = s; query = "" } label: {
                    HStack { Text(s.title).bold(); Text(s.artist).opacity(0.7); Spacer() }
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: query) {
            guard !query.isEmpty else { results = []; return }
            try? await Task.sleep(for: .milliseconds(200))
            var f = SearchFilters()
            f.readyOnly = true
            results = ((try? await model.client?.search(query, filters: f))?.songs ?? []).filter { ($0.lyricsKind ?? .plain) >= .word }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(say("Options")).font(.headline)
            Picker(say("Juge"), selection: $strictness) {
                Text(say("Juge : \(model.state.settings.quiz.strictness.title)")).tag(QuizStrictness?.none)
                ForEach(QuizStrictness.allCases, id: \.self) { Text(say("Juge : \($0.title)")).tag(QuizStrictness?.some($0)) }
            }
            Picker(say("Temps"), selection: $timer) {
                Text(say("Temps illimité")).tag(0.0)
                ForEach(Set([15.0, 20, 30, 45, 60, timer]).subtracting([0]).sorted(), id: \.self) { Text(say("\(Int($0)) s pour répondre")).tag($0) }
            }
            if format == .match { Toggle(say("Finale pour le gagnant"), isOn: $finale) }
            if format == .parcours { Toggle(say("Quitte ou double à la fin"), isOn: $finale) }
            if format == .ensemble { Stepper(say("\(rounds) manches"), value: $rounds, in: 3...20) }
            let j = model.state.settings.quiz.jokers
            let replays = model.state.settings.quiz.replaysPerSong
            Label(format == .entrainement ? say("Jokers illimités")
                  : format == .match ? say("Thèmes : \(replays) réécoute\(replays > 1 ? "s" : "") par chanson · finale : 1 joker Initiales")
                  : say("Jokers : \(j.deuxMots) Deux mots, \(j.initiales) Initiales, \(j.reecoute) Réécoute"), systemImage: "sparkles")
                .font(.footnote).opacity(0.8)
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
    }

    private var holderLine: String {
        guard let s = stats, let h = s.holderName else { return say("Pas encore de tenant du titre : le premier choisi défend le titre.") }
        let w = s.holderWins ?? 0
        return say("Tenant du titre : \(h), \(w) victoire\(w > 1 ? "s" : "") · cagnotte \((s.holderCagnotte ?? 0).formatted()) pts")
    }

    private func toggle(_ id: SingerID) {
        if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else {
            picked.append(id)
            if picked.count > maxPlayers {
                // The title holder stays: a third pick replaces the challenger.
                if format == .match, (stats?.holderSingerIDs ?? []).contains(picked[0]) { picked.remove(at: 1) } else { picked.removeFirst(picked.count - maxPlayers) }
            }
        }
    }

    private func trim() { if picked.count > maxPlayers { picked = Array(picked.suffix(maxPlayers)) } }

    private func start() {
        let singers = picked.compactMap { id in model.state.singers.first { $0.id == id } }
        let pad = model.saved?.padID
        var players: [QuizPlayer]
        if team, format == .ensemble, singers.count > 1 {
            players = [QuizPlayer(name: singers.map(\.name).joined(separator: " & "), emoji: singers[0].emoji, colorHex: singers[0].colorHex, singerIDs: singers.map(\.id), padID: pad)]
        } else {
            players = singers.map { s in
                let mine = singers.count == 1 || s.id == model.currentSingerID
                return QuizPlayer(name: s.name, emoji: s.emoji, colorHex: s.colorHex, singerIDs: [s.id], padID: mine ? pad : nil)
            }
        }
        model.send(.quizStart(QuizSetup(format: format, players: players, songID: format == .entrainement ? song?.id : nil,
                                        strictness: strictness, answerSeconds: timer,
                                        finale: format == .match || format == .parcours ? finale : nil, partyRounds: format == .ensemble ? rounds : nil)))
    }
}

struct QuizStatsCard: View {
    var stats: QuizStats?

    var body: some View {
        if let s = stats, s.games > 0 {
            VStack(alignment: .leading, spacing: 10) {
                Text(say("Vos statistiques")).font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow { Text(say("Parties")).opacity(0.7); Text("\(s.games)").bold() }
                    GridRow { Text(say("Meilleur score")).opacity(0.7); Text(s.bestScorer.map { "\(s.bestScore) (\($0))" } ?? "\(s.bestScore)").bold() }
                    GridRow { Text(say("Mots justes")).opacity(0.7); Text("\(Int((s.wordAccuracy * 100).rounded())) %").bold() }
                    GridRow { Text(say("Plus longue série")).opacity(0.7); Text(s.streakHolder.map { "\(s.longestStreak) (\($0))" } ?? "\(s.longestStreak)").bold() }
                    if let t = s.favouriteThemes.first { GridRow { Text(say("Thème favori")).opacity(0.7); Text(say(t.name)).bold() } }
                    if let h = s.holderName {
                        GridRow { Text(say("Tenant du titre")).opacity(0.7); Text(h).bold() }
                        GridRow { Text(say("Victoires")).opacity(0.7); Text("\(s.holderWins ?? 0)").bold() }
                        GridRow { Text(say("Sa cagnotte")).opacity(0.7); Text("\((s.holderCagnotte ?? 0).formatted()) pts").bold() }
                    }
                    if let c = s.cagnottes?.first, c.name != s.holderName {
                        GridRow { Text(say("Plus grosse cagnotte")).opacity(0.7); Text("\(c.name) · \(c.count.formatted())").bold() }
                    }
                }
                .font(.subheadline)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
        }
    }
}

// MARK: Pupitre

/// The answering player's tablet: their turn, their slots, their jokers.
struct QuizPupitre: View {
    var q: QuizState
    var playerID: String
    @Environment(PadModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            main
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            QuizSideColumn(q: q, playerID: playerID)
                .frame(width: 300)
        }
        .padding(.vertical, 12)
        .task(id: q.gameID) {
            if !model.phoneMicOn, q.player(playerID)?.micSourceID == nil, q.recognition?.typingOnly != true { model.quizTurnedMicOn = true; model.togglePhoneMic() }
        }
    }

    @ViewBuilder private var main: some View {
        switch q.phase {
        case .intro:
            VStack(spacing: 20) {
                QuizWordmark(size: 72)
                Text(say("C'est à vous, \(q.player(playerID)?.name ?? "") !")).font(.title.bold())
            }
        case .board:
            QuizThemeChoice(q: q, mine: true)
        case .songChoice:
            QuizSongChoicePane(q: q, mine: true)
        case .stopped, .answering, .locked, .suspense, .reveal:
            QuizAnswerPane(q: q, playerID: playerID)
        case .finaleOffer:
            QuizFinaleButtons(q: q)
        default:
            QuizMiniStage(q: q)
        }
    }
}

/// The TV picture, inside the tablet.
struct QuizMiniStage: View {
    var q: QuizState
    @Environment(PadModel.self) private var model

    var body: some View {
        TVStageView(model: model.quizStage(q)) { q.clock?.position(at: .now.addingTimeInterval(model.clockOffset)) ?? 0 }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 28))
            .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct QuizThemeChoice: View {
    var q: QuizState
    var mine: Bool
    @Environment(PadModel.self) private var model

    var body: some View {
        VStack(spacing: 24) {
            let who = q.currentPlayerIDs.first.flatMap(q.player)?.name ?? say("Le joueur")
            Text(mine ? say("\(who), choisissez un thème") : say("\(who) choisit un thème…")).font(.title.bold())
            if q.format == .match {
                Text(say("Plus le thème vaut de points, plus il manque de mots. Tout juste : les points ; une erreur : 0.")).font(.callout).opacity(0.75)
            }
            HStack(spacing: q.themes.count > 3 ? 12 : 24) {
                ForEach(q.themes) { t in
                    let chosen = q.chosenThemeID == t.id
                    Button { model.send(.quizChooseTheme(themeID: t.id)) } label: {
                        VStack(spacing: 14) {
                            if let pts = t.points {
                                Text("\(pts)").font(.system(size: 48, weight: .black, design: .rounded)).foregroundStyle(QuizLook.gold).monospacedDigit()
                            }
                            Image(systemName: t.symbol).font(.system(size: t.points == nil ? 56 : 30)).foregroundStyle(QuizLook.gold)
                            Text(say(t.name)).font(.system(size: q.themes.count > 3 ? 20 : 30, weight: .black, design: .rounded)).multilineTextAlignment(.center)
                                .lineLimit(3).minimumScaleFactor(0.7)
                            if let pts = t.points, let w = QuizEngine.themeWords[pts] {
                                Text(w.lowerBound == w.upperBound ? say("\(w.lowerBound) mots") : say("\(w.lowerBound) à \(w.upperBound) mots")).font(.caption.bold()).opacity(0.7)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 240)
                        .padding(q.themes.count > 3 ? 10 : 20)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(chosen ? .regular.tint(QuizLook.gold.opacity(0.35)).interactive() : .regular.interactive(), in: RoundedRectangle(cornerRadius: 32))
                    .scaleEffect(chosen ? 1.04 : 1)
                    .opacity(q.chosenThemeID != nil && !chosen ? 0.4 : 1)
                    .disabled(!mine || q.chosenThemeID != nil)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: q.chosenThemeID)
    }
}

/// How loud the original singers are before the blank: set at the start of each song, faded out before the missing words.
struct QuizVoiceControl: View {
    var q: QuizState
    @Environment(PadModel.self) private var model
    @State private var value: Double?

    static func shown(_ q: QuizState) -> Bool {
        [.intro, .board, .songChoice, .roundIntro, .duelNext, .songReveal, .playing, .approach, .playOut].contains(q.phase)
    }

    var body: some View {
        let level = value ?? q.voiceVolume ?? model.state.settings.quiz.originalVoice
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(say("Voix d'origine"), systemImage: "person.wave.2.fill").font(.headline)
                Spacer()
                Text("\(Int((level * 100).rounded())) %").font(.headline.monospacedDigit()).foregroundStyle(QuizLook.gold)
            }
            HStack(spacing: 12) {
                Button { set(0) } label: { Image(systemName: "speaker.slash.fill") }.buttonStyle(.plain)
                Slider(value: Binding(get: { level }, set: { set($0) }), in: 0...1, step: 0.05).tint(QuizLook.gold)
                Button { set(1) } label: { Image(systemName: "speaker.wave.3.fill") }.buttonStyle(.plain)
            }
            .font(.title3)
            Text(say("Coupée juste avant les paroles manquantes, elle revient après.")).font(.caption).opacity(0.7)
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
        .onChange(of: q.voiceVolume) { _, _ in value = nil }
    }

    private func set(_ v: Double) {
        value = v
        model.send(.quizVoice(volume: v))
    }
}

struct QuizFinaleButtons: View {
    var q: QuizState
    @Environment(PadModel.self) private var model

    var body: some View {
        if q.format == .parcours { parcours } else { match }
    }

    /// Parcours: the whole score doubled or halved on one last song.
    private var parcours: some View {
        let score = q.scores[q.currentPlayerIDs.first ?? ""] ?? 0
        return VStack(spacing: 28) {
            Text(say("Quitte ou double ?")).font(.system(size: 44, weight: .black, design: .rounded)).foregroundStyle(QuizLook.gold)
            Text(say("\(score) points en jeu : juste, ils doublent (\(score * 2)) ; une erreur, ils sont divisés par deux (\(score / 2))."))
                .multilineTextAlignment(.center).font(.title3).opacity(0.85).frame(maxWidth: 560)
            HStack(spacing: 20) {
                Button { model.send(.quizFinale(play: false)) } label: {
                    Label(say("Je m'arrête (\(score))"), systemImage: "hand.raised.fill").font(.title2.bold()).padding(.vertical, 14).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                Button { model.send(.quizFinale(play: true)) } label: {
                    Label(say("Quitte ou double"), systemImage: "flame.fill").font(.title2.bold()).padding(.vertical, 14).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(QuizLook.gold)
            }
            .frame(maxWidth: 620)
        }
    }

    @ViewBuilder private var match: some View {
        let secured = q.finaleSecured ?? 0
        let stake = q.finaleStake ?? 0
        let double = (q.finaleStep ?? 0) >= (q.finaleValues?.count ?? 5)
        VStack(spacing: 28) {
            Text(double ? say("Quitte ou double ?") : say("Je m'arrête ou je continue ?")).font(.system(size: 44, weight: .black, design: .rounded)).foregroundStyle(QuizLook.gold)
            Text(double
                 ? say("Un dernier blanc : juste, la cagnotte double (\(stake.formatted()) pts). Une erreur : la finale ne rapporte rien.")
                 : say("Vous avez \(secured.formatted()) pts sécurisés. Palier suivant : \(stake.formatted()) pts. Une erreur : vous gardez \(secured.formatted()) pts."))
                .multilineTextAlignment(.center).font(.title3).opacity(0.85).frame(maxWidth: 560)
            HStack(spacing: 20) {
                Button { model.send(.quizFinale(play: false)) } label: {
                    Label(say("Je m'arrête (\(secured.formatted()))"), systemImage: "hand.raised.fill").font(.title2.bold()).padding(.vertical, 14).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                Button { model.send(.quizFinale(play: true)) } label: {
                    Label(double ? say("Quitte ou double") : say("Je continue"), systemImage: "flame.fill").font(.title2.bold()).padding(.vertical, 14).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(QuizLook.gold)
            }
            .frame(maxWidth: 620)
        }
    }
}

/// Two songs of the chosen theme (or for the finale): the player keeps one, the other is not played.
struct QuizSongChoicePane: View {
    var q: QuizState
    var mine: Bool
    @Environment(PadModel.self) private var model

    var body: some View {
        let who = q.currentPlayerIDs.first.flatMap(q.player)?.name ?? say("Le joueur")
        VStack(spacing: 24) {
            if let t = q.themes.first(where: { $0.id == q.chosenThemeID }) {
                Text(say("\(t.name) · \(t.points ?? 0) points")).font(.title2.bold()).foregroundStyle(QuizLook.gold)
            } else if q.stage == .finale {
                Text(say("La finale")).font(.title2.bold()).foregroundStyle(QuizLook.gold)
            }
            Text(mine ? say("\(who), choisissez votre chanson") : say("\(who) choisit sa chanson…")).font(.title.bold())
            HStack(spacing: 24) {
                ForEach(q.songChoices ?? []) { song in
                    Button { model.send(.quizChooseTheme(themeID: "song-\(song.id)")) } label: {
                        VStack(spacing: 12) {
                            Image(systemName: "music.note").font(.system(size: 44)).foregroundStyle(QuizLook.gold)
                            Text(song.title).font(.system(size: 28, weight: .black, design: .rounded)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6)
                            Text(song.artist).font(.title3).opacity(0.75).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 240)
                        .padding(20)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 32))
                    .disabled(!mine)
                }
            }
        }
    }
}

/// Shared song: the player waiting for their turn sees and hears nothing of it.
struct QuizIsolatedScreen: View {
    var q: QuizState
    var playerID: String
    @Environment(PadModel.self) private var model

    var body: some View {
        VStack(spacing: 30) {
            Image(systemName: "eye.slash.fill").font(.system(size: 90, weight: .semibold)).foregroundStyle(QuizLook.gold)
            Text(say("Vous êtes isolé, ne regardez pas")).font(.system(size: 46, weight: .black, design: .rounded)).multilineTextAlignment(.center)
            Text(say("\(q.player(playerID)?.name ?? "") chantera la même chanson juste après.\nTournez-vous et attendez votre tour."))
                .font(.title3).opacity(0.8).multilineTextAlignment(.center)
            // One tablet for both players: the one who sings now takes it.
            ForEach(q.currentPlayerIDs.compactMap(q.player).filter { $0.padID == nil }) { p in
                Button { model.send(.quizClaim(playerID: p.id)) } label: {
                    Label(say("C'est à moi de chanter : \(p.name)"), systemImage: "hand.raised.fill")
                }
                .buttonStyle(.glassProminent)
            }
            if model.isHost {
                Button { model.send(.quizControl(q.paused ? .resume : .pause)) } label: {
                    Label(q.paused ? say("Reprendre") : say("Pause"), systemImage: q.paused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.glass)
                .padding(.top, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.85).ignoresSafeArea())
        .task(id: q.gameID) {
            // Nothing to hear from this tablet while isolated.
            if model.phoneMicOn { model.togglePhoneMic() }
        }
    }
}

/// Big slots: the live transcript fills them, a tap edits one with the keyboard.
struct QuizAnswerPane: View {
    /// In the party game the shared state hides every answer; this iPad gets its own player's words privately.
    private var mine: [String] {
        if q.format == .ensemble, q.verdicts == nil { return model.quizTranscripts[playerID]?.words ?? [] }
        return q.guesses[playerID]?.words ?? []
    }

    var q: QuizState
    var playerID: String
    @Environment(PadModel.self) private var model
    @State private var editing: Int?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let g = q.guesses[playerID]
        let words = mine
        let open = q.phase.answering && g?.locked != true
        VStack(spacing: 26) {
            if let last = q.lines?.last {
                Text(last.text).font(.title2.weight(.semibold)).opacity(0.6).multilineTextAlignment(.center)
            }
            if let blank = q.blank {
                FlowRow(spacing: 12, lineSpacing: 18) {
                    ForEach(0..<blank.wordCount, id: \.self) { i in
                        slot(i, blank: blank, words: words, open: open)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            listeningRow(open: open)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: q.revealedCount)
        .onChange(of: q.phase) { if !q.phase.answering { editing = nil } }
    }

    @ViewBuilder private func slot(_ i: Int, blank: QuizBlank, words: [String], open: Bool) -> some View {
        let hint = blank.seen(by: playerID).hints.first { $0.index == i }
        let word = hint?.kind == "word" ? (hint?.text ?? "") : (words.indices.contains(i) ? words[i] : "")
        let letters = blank.letterCounts.indices.contains(i) ? blank.letterCounts[i] : 4
        let flipped = q.verdicts != nil && i < q.revealedCount
        let right = q.verdicts?[playerID].flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? false
        let width = max(CGFloat(letters) * 19, 70) + 34
        VStack(spacing: 6) {
            ZStack {
                if editing == i {
                    TextField("", text: $text)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .submitLabel(.next)
                        .onSubmit { commit(i, count: blank.wordCount) }
                } else {
                    Text(word.isEmpty ? (hint?.kind == "initial" ? "\(hint?.text ?? "")…" : " ") : word)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(flipped ? .black.opacity(0.85) : (hint?.kind == "word" ? QuizLook.right : .white))
                        .opacity(word.isEmpty && hint?.kind == "initial" ? 0.5 : 1)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .padding(.horizontal, 14)
            .frame(width: width, height: 62)
            .background(flipped ? (right ? QuizLook.right : QuizLook.wrong) : .clear, in: .capsule)
            .glassEffect(.regular.interactive(open && hint?.kind != "word"), in: .capsule)
            .overlay(Capsule().strokeBorder(border(i, hint: hint, flipped: flipped, right: right), lineWidth: 2.5))
            .contentShape(.capsule)
            .onTapGesture {
                guard open, hint?.kind != "word" else { return }
                if let e = editing, e != i { commit(e, count: blank.wordCount, advance: false) }
                editing = i
                text = word
                focused = true
            }
            if flipped, !right, let e = q.expectedWords, e.indices.contains(i) {
                Text(e[i]).font(.headline.weight(.heavy)).foregroundStyle(QuizLook.gold)
            } else if q.verdicts == nil, model.state.settings.quiz.showLetterCount {
                Text(blank.masks.indices.contains(i) ? blank.masks[i].replacingOccurrences(of: "_", with: "•") : "")
                    .font(.caption.monospaced()).opacity(0.5)
            }
        }
    }

    private func border(_ i: Int, hint: QuizHint?, flipped: Bool, right: Bool) -> Color {
        if flipped { return right ? QuizLook.right : QuizLook.wrong }
        if editing == i { return .white }
        if q.guesses[playerID]?.locked == true || hint?.kind == "word" { return QuizLook.gold }
        return .white.opacity(0.3)
    }

    private func commit(_ i: Int, count: Int, advance: Bool = true) {
        model.send(.quizEditWord(.init(index: i, text: text.trimmingCharacters(in: .whitespaces), playerID: playerID)))
        if advance, i + 1 < count {
            editing = i + 1
            let words = mine
            text = words.indices.contains(i + 1) ? words[i + 1] : ""
        } else {
            editing = nil
            focused = false
        }
    }

    @ViewBuilder private func listeningRow(open: Bool) -> some View {
        if q.phase == .locked || q.guesses[playerID]?.locked == true, q.verdicts == nil {
            Label(say("Réponse validée"), systemImage: "lock.fill").font(.title3.bold()).foregroundStyle(QuizLook.gold)
        } else if open {
            HStack(spacing: 14) {
                if q.recognition?.typingOnly == true {
                    Label(say("Touchez une case pour écrire"), systemImage: "keyboard")
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 15)) { _ in
                        MicLevelBar(level: model.phoneMicOn ? CGFloat(model.phoneMic.level) : 0)
                    }
                    .frame(width: 120, height: 10)
                    Text(q.listening[playerID] == true ? say("J'écoute…") : say("Chantez la suite !")).font(.headline)
                    let heard = model.quizTranscripts[playerID]?.words.filter { !$0.isEmpty } ?? []
                    if !heard.isEmpty {
                        Text("« \(heard.joined(separator: " ")) »").italic().opacity(0.75).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            if editing == nil {
                Text(say("Un mot mal compris ? Touchez sa case pour le corriger, puis « Je valide mes paroles ».")).font(.callout).opacity(0.7)
            }
        }
    }
}

struct MicLevelBar: View {
    var level: CGFloat

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                Capsule().fill(LinearGradient(colors: [QuizLook.right, QuizLook.gold], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(4, g.size.width * min(1, level)))
            }
        }
        .animation(.linear(duration: 0.08), value: level)
    }
}

/// Right column of the pupitre: who plays, jokers, re-sing, clear, lock; and the host's tools.
struct QuizSideColumn: View {
    var q: QuizState
    var playerID: String
    @Environment(PadModel.self) private var model

    var body: some View {
        let g = q.guesses[playerID]
        let open = q.phase.answering && g?.locked != true
        ScrollView {
            VStack(spacing: 14) {
                if let p = q.player(playerID) {
                    HStack {
                        Circle().fill(Color(hex: p.colorHex)).frame(width: 14, height: 14)
                        Text(p.name).font(.title3.bold())
                        Spacer()
                        if q.stage == .finale {
                            Text("\((q.finaleSecured ?? 0).formatted()) pts").font(.title3.bold().monospacedDigit()).foregroundStyle(QuizLook.gold).contentTransition(.numericText())
                        } else if !q.practice {
                            Text("\(q.scores[p.id] ?? 0)").font(.title2.bold().monospacedDigit()).contentTransition(.numericText())
                        }
                    }
                    .padding(14)
                    .glassEffect(.regular.tint(Color(hex: p.colorHex).opacity(0.2)), in: RoundedRectangle(cornerRadius: 20))
                }
                if QuizVoiceControl.shown(q) { QuizVoiceControl(q: q) }
                if q.blank != nil, ![.board, .intro, .finaleOffer, .songChoice, .roundIntro].contains(q.phase) {
                    jokers(open: open)
                    HStack(spacing: 10) {
                        Button { model.send(.quizResing(playerID: playerID)) } label: { Label(say("Rechanter"), systemImage: "mic.fill").frame(maxWidth: .infinity) }
                        Button { model.send(.quizGuess(.init(words: Array(repeating: "", count: q.blank?.wordCount ?? 0), playerID: playerID))) } label: {
                            Label(say("Effacer"), systemImage: "delete.left").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .disabled(!open)
                    if q.phase.answering || q.phase == .locked {
                        HoldToLockButton(hold: model.state.settings.quiz.holdToLock, locked: g?.locked == true) {
                            model.send(.quizLock(playerID: playerID))
                        }
                    }
                }
                if model.isHost { QuizHostTools(q: q) }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func jokers(open: Bool) -> some View {
        let left = q.jokersLeft[playerID] ?? QuizJokerCounts(deuxMots: 0, initiales: 0, reecoute: 0)
        // The match gives only some jokers (replays in the themes, initials in the finale): the others are not shown.
        let kinds = QuizJokerKind.allCases.filter { q.format != .match || left[$0] > 0 || q.stage == .finale && $0 == .initiales || q.stage == .themes && $0 == .reecoute }
        return HStack(spacing: 10) {
            ForEach(kinds, id: \.self) { k in
                let n = left[k]
                Button { model.send(.quizJoker(.init(kind: k, playerID: playerID))) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: k.symbol).font(.title2)
                        Text(k.title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                        Text(n >= QuizJokerCounts.unlimited.deuxMots ? "∞" : "×\(n)").font(.caption2).opacity(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 80)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18))
                .opacity(n > 0 && open ? 1 : 0.35)
                .disabled(n <= 0 || !open)
            }
        }
    }
}

/// "Je valide": a hold with a filling ring when the setting asks for it, else a tap.
struct HoldToLockButton: View {
    var hold: Bool
    var locked: Bool
    var action: () -> Void
    @GestureState private var pressing = false
    @State private var fill: CGFloat = 0

    var body: some View {
        ZStack {
            Capsule().fill(locked ? QuizLook.gold.opacity(0.35) : QuizLook.gold)
            Capsule().trim(from: 0, to: fill).stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .padding(3)
            Label(locked ? say("Validé") : say("Je valide mes paroles"), systemImage: locked ? "lock.fill" : "checkmark.seal.fill")
                .font(.title2.weight(.heavy))
                .foregroundStyle(.black.opacity(0.85))
        }
        .frame(height: 76)
        .scaleEffect(pressing ? 0.96 : 1)
        .contentShape(.capsule)
        .gesture(LongPressGesture(minimumDuration: 0.5).updating($pressing) { v, s, _ in s = v }.onEnded { _ in action() }, including: hold && !locked ? .all : .none)
        .onTapGesture { if !hold, !locked { action() } }
        .onChange(of: pressing) { _, p in withAnimation(p ? .linear(duration: 0.5) : .easeOut(duration: 0.2)) { fill = p ? 1 : 0 } }
        .sensoryFeedback(.success, trigger: locked) { _, now in now }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if !locked { action() } }
        .disabled(locked)
    }
}

// MARK: Spectator and host

struct QuizSpectator: View {
    var q: QuizState
    @Environment(PadModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Group {
                if q.phase == .board {
                    QuizThemeChoice(q: q, mine: model.isHost)
                } else if q.phase == .songChoice {
                    QuizSongChoicePane(q: q, mine: model.isHost)
                } else {
                    QuizMiniStage(q: q)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ScrollView {
                VStack(spacing: 14) {
                    scoreboard
                    if QuizVoiceControl.shown(q) { QuizVoiceControl(q: q) }
                    claims
                    if model.isHost { QuizHostTools(q: q) }
                }
            }
            .scrollIndicators(.hidden)
            .frame(width: 300)
        }
        .padding(.vertical, 12)
    }

    private var scoreboard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(q.format.title, systemImage: q.format.symbol).font(.headline)
                Spacer()
                Text(q.phase.title).font(.caption).opacity(0.7)
            }
            ForEach(q.players) { p in
                HStack {
                    Circle().fill(Color(hex: p.colorHex)).frame(width: 12, height: 12)
                    if p.id == q.holderID, q.format == .match { Image(systemName: "crown.fill").foregroundStyle(QuizLook.gold).font(.caption) }
                    Text(p.name).fontWeight(q.currentPlayerIDs.contains(p.id) ? .heavy : .regular)
                    if q.isIsolated(p.id) { Image(systemName: "eye.slash.fill").font(.caption).opacity(0.7) }
                    if q.guesses[p.id]?.locked == true { Image(systemName: "lock.fill").foregroundStyle(QuizLook.gold).font(.caption) }
                    Spacer()
                    if !q.practice { Text("\(q.scores[p.id] ?? 0)").monospacedDigit().bold() }
                }
            }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
    }

    /// Players without a tablet yet: this one can take them.
    @ViewBuilder private var claims: some View {
        let free = q.players.filter { $0.padID == nil }
        if !free.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(say("Vous jouez ?")).font(.headline)
                ForEach(free) { p in
                    Button { model.send(.quizClaim(playerID: p.id)) } label: {
                        Label(say("C'est moi : \(p.name)"), systemImage: "hand.raised.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Color(hex: p.colorHex))
                }
            }
        }
    }
}

/// Pause, skip, replay, end and the referee, for host tablets.
struct QuizHostTools: View {
    var q: QuizState
    @Environment(PadModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(say("Hôte")).font(.headline)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    button(q.paused ? say("Reprendre") : say("Pause"), q.paused ? "play.fill" : "pause.fill") { model.send(.quizControl(q.paused ? .resume : .pause)) }
                    button(say("Suivant"), "chevron.right.2") { model.send(.quizControl(.next)) }
                }
                GridRow {
                    button(say("Rejouer"), "arrow.counterclockwise") { model.send(.quizControl(.replay)) }
                    button(say("Passer"), "forward.fill") { model.send(.quizControl(.skip)) }
                }
                GridRow {
                    if q.phase.answering {
                        button(say("Tout valider"), "lock.fill") { model.send(.quizLock(playerID: nil)) }
                    } else {
                        Color.clear.frame(height: 1)
                    }
                    button(say("Terminer"), "stop.fill", role: .destructive) { model.send(.quizControl(.end)) }
                }
            }
            if q.verdicts != nil { referee }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
    }

    private func button(_ title: String, _ symbol: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) { Label(title, systemImage: symbol).font(.subheadline.bold()).frame(maxWidth: .infinity) }
            .buttonStyle(.glass)
    }

    /// After the reveal: a tap on a word flips its verdict when the recognizer misheard.
    private var referee: some View {
        let ids = q.format == .ensemble ? q.players.map(\.id) : q.currentPlayerIDs
        return VStack(alignment: .leading, spacing: 8) {
            Text(say("Arbitre : touchez un mot pour changer le verdict")).font(.caption).opacity(0.75)
            ForEach(ids, id: \.self) { id in
                let words = q.guesses[id]?.words ?? []
                let v = q.verdicts?[id] ?? []
                VStack(alignment: .leading, spacing: 4) {
                    Text(q.player(id)?.name ?? "").font(.caption.bold())
                    FlowRow(spacing: 6, lineSpacing: 6) {
                        ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                            let ok = v.indices.contains(i) && v[i]
                            Button { model.send(.quizOverride(.init(playerID: id, index: i, correct: !ok))) } label: {
                                Text(w.isEmpty ? "—" : w).font(.subheadline.bold()).foregroundStyle(.black.opacity(0.85))
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(ok ? QuizLook.right : QuizLook.wrong, in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.top, 6)
    }
}

// MARK: After the game

struct QuizPostGame: View {
    var q: QuizState
    var newGame: () -> Void
    @Environment(PadModel.self) private var model
    @State private var stats: QuizStats?
    @State private var shown = false

    var body: some View {
        let ranked = q.ranking
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 18) {
                QuizWordmark(size: 48)
                if let t = q.title.map(say) {
                    Text(t).font(.system(size: 36, weight: .black, design: .rounded)).foregroundStyle(QuizLook.gold)
                }
                ForEach(Array(ranked.enumerated()), id: \.element.id) { i, p in
                    HStack(spacing: 12) {
                        Text("\(i + 1)").font(.title2.bold()).opacity(0.6).frame(width: 30)
                        Circle().fill(Color(hex: p.colorHex)).frame(width: 16, height: 16)
                        Text(p.name).font(.title2.bold())
                        Spacer()
                        if !q.practice {
                            Text("\(shown ? q.scores[p.id] ?? 0 : 0)").font(.system(size: 40, weight: .black, design: .rounded).monospacedDigit())
                                .contentTransition(.numericText())
                        }
                    }
                    .padding(14)
                    .glassEffect(.regular.tint(Color(hex: p.colorHex).opacity(i == 0 ? 0.25 : 0.08)), in: RoundedRectangle(cornerRadius: 20))
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 20)
                    .animation(.spring(response: 0.6, dampingFraction: 0.8).delay(Double(i) * 0.15), value: shown)
                }
                if q.format == .match, let c = q.champion {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(say("\(c.name) : tenant du titre, \(c.streak) victoire\(c.streak > 1 ? "s" : "")"), systemImage: "crown.fill").font(.title3.bold())
                        if q.stage == .finale {
                            Text(say("Finale : \((q.finaleSecured ?? 0).formatted()) pts gagnés")).font(.headline).foregroundStyle(QuizLook.gold)
                        }
                        Text(say("Cagnotte : \((c.cagnotte ?? 0).formatted()) pts")).font(.headline).opacity(0.85)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular.tint(QuizLook.gold.opacity(0.15)), in: RoundedRectangle(cornerRadius: 20))
                }
                HStack(spacing: 12) {
                    Button(action: newGame) { Label(say("Nouvelle partie"), systemImage: "arrow.clockwise").font(.title3.bold()).padding(.vertical, 6) }
                        .buttonStyle(.glassProminent).tint(QuizLook.gold)
                    if model.canControlLive {
                        Button { model.send(.setMode(.karaoke)) } label: { Label(say("Revenir au karaoké"), systemImage: "music.mic").font(.title3).padding(.vertical, 6) }.buttonStyle(.glass)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 12) {
                Text(say("Toutes vos parties")).font(.headline)
                if let s = stats {
                    tile("\(Int((s.wordAccuracy * 100).rounded())) %", say("de mots justes"), 0)
                    tile("\(Int((s.roundAccuracy * 100).rounded())) %", say("de manches réussies"), 1)
                    tile("\(s.jokersUsed)", say("jokers utilisés"), 2)
                    if let t = s.averageSecondsToLock { tile(String(format: "%.1f s", t), say("pour valider, en moyenne"), 3) }
                    tile("\(s.longestStreak)", s.streakHolder.map { say("plus longue série (\($0))") } ?? say("plus longue série"), 4)
                } else {
                    ProgressView()
                }
            }
            .frame(width: 300)
        }
        .padding(.vertical, 12)
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            shown = true
            try? await Task.sleep(for: .seconds(1))
            stats = try? await model.client?.quizStats()
        }
    }

    private func tile(_ value: String, _ label: String, _ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 30, weight: .heavy, design: .rounded))
            Text(label).font(.caption).opacity(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
        .transition(.move(edge: .trailing).combined(with: .opacity))
        .animation(.spring(response: 0.5, dampingFraction: 0.8).delay(Double(i) * 0.1), value: stats)
    }
}
