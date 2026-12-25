import SingCore
import SingDesign
import SingHost
import SwiftUI

/// "La Suite !" on the Mac: set up a game, then run it as the host (controls and referee).
struct QuizPane: View {
    var host: HostController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .firstTextBaseline) {
                    QuizWordmark(size: 40).foregroundStyle(.primary)
                    Spacer()
                    if host.mode != .quiz {
                        Button(say("Passer en mode La Suite !")) { host.setMode(.quiz) }.buttonStyle(.glassProminent)
                    }
                }
                if let q = host.quiz?.state, q.phase != .gameOver {
                    QuizHostControls(host: host, q: q)
                } else {
                    if let q = host.quiz?.state {
                        QuizResultBanner(q: q, rematch: nil)
                    }
                    QuizSetupForm(host: host)
                    QuizStatsSection(host: host)
                }
            }
            .padding(24)
        }
        .navigationTitle(say("La Suite !"))
    }
}

struct QuizSetupForm: View {
    var host: HostController
    @State private var format: QuizFormat = .match
    @State private var picked: [SingerID] = []
    @State private var team = false
    @State private var mics: [SingerID: String] = [:]
    @State private var strictness: QuizStrictness?
    @State private var timer: Double = 0
    @State private var finale = true
    @State private var rounds = 8
    @State private var songID: SongID?
    @State private var starting = false

    private var maxPlayers: Int {
        switch format {
        case .match, .duel: 2
        case .ensemble: 8
        case .parcours, .entrainement: 1
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if host.quizSuspended != nil {
                HStack {
                    Label(say("Une partie est en pause."), systemImage: "pause.circle")
                    Spacer()
                    Button(say("Reprendre la partie")) { host.quizFromMac(.quizResume) }.buttonStyle(.glassProminent)
                }
                .padding(16)
                .glassEffect(.regular.tint(.orange.opacity(0.15)), in: RoundedRectangle(cornerRadius: 18))
            }
            Text(say("Nouvelle partie")).font(.title2.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                ForEach(QuizFormat.allCases, id: \.self) { f in
                    Button { withAnimation(.snappy) { format = f; trimPlayers() } } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(systemName: f.symbol).font(.title)
                            Text(f.title).font(.headline)
                            Text(f.subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                        .padding(14)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(format == f ? .regular.tint(.orange.opacity(0.35)).interactive() : .regular.interactive(), in: RoundedRectangle(cornerRadius: 18))
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(format == .match ? say("Le tenant du titre et le challenger") : format == .duel ? say("Les deux joueurs") : (format == .ensemble ? say("Les joueurs") : say("Le joueur"))).font(.headline)
                    Spacer()
                    Text("\(picked.count)/\(maxPlayers)").foregroundStyle(.secondary)
                }
                if format == .match {
                    Text(holderLine).font(.callout).foregroundStyle(.secondary)
                }
                FlowLayout(spacing: 8) {
                    ForEach(host.singers.filter { $0.isGuest != true }) { s in
                        let on = picked.contains(s.id)
                        Button { toggle(s.id) } label: {
                            HStack(spacing: 6) {
                                Circle().fill(Color(hex: s.colorHex)).frame(width: 10, height: 10)
                                if let e = s.emoji { Text(e) }
                                Text(s.name)
                                if format == .match, host.quizHolder?.singerIDs.contains(s.id) == true { Image(systemName: "crown.fill").foregroundStyle(.yellow) }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(on ? .regular.tint(Color(hex: s.colorHex).opacity(0.45)).interactive() : .regular.interactive(), in: .capsule)
                    }
                }
                if !picked.isEmpty, !host.micSources.isEmpty {
                    ForEach(team ? Array(picked.prefix(1)) : picked, id: \.self) { id in
                        Picker(say("Micro de \(team ? "l'équipe" : name(id))"), selection: Binding(get: { mics[id] ?? "" }, set: { mics[id] = $0.isEmpty ? nil : $0 })) {
                            Text(say("Automatique")).tag("")
                            ForEach(host.micSources) { m in Text(m.name).tag(m.id) }
                        }
                        .frame(maxWidth: 420)
                    }
                }
            }

            Form {
                Picker(say("Juge"), selection: $strictness) {
                    Text(say("Réglage par défaut (\(host.settings.quiz.strictness.title))")).tag(QuizStrictness?.none)
                    ForEach(QuizStrictness.allCases, id: \.self) { Text($0.title).tag(QuizStrictness?.some($0)) }
                }
                Picker(say("Temps pour répondre"), selection: $timer) {
                    Text(say("Illimité")).tag(0.0)
                    ForEach(Set([15.0, 20, 30, 45, 60, timer]).subtracting([0]).sorted(), id: \.self) { Text("\(Int($0)) s").tag($0) }
                }
                if format == .match { Toggle(say("Finale pour le gagnant"), isOn: $finale) }
                if format == .parcours { Toggle(say("Quitte ou double à la fin"), isOn: $finale) }
                if format == .ensemble { Stepper(say("\(rounds) manches"), value: $rounds, in: 3...20) }
                if format == .entrainement {
                    Picker(say("Chanson"), selection: $songID) {
                        Text(say("Au hasard")).tag(SongID?.none)
                        ForEach(host.songs.filter { $0.readiness == .ready && ($0.lyricsKind ?? .plain) >= .word }) { s in
                            Text("\(s.title) · \(s.artist)").tag(SongID?.some(s.id))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(maxWidth: 640)

            Button {
                starting = true
                host.quizFromMac(.quizStart(setup))
                Task { try? await Task.sleep(for: .seconds(2)); starting = false }
            } label: {
                Label(say("Commencer"), systemImage: "play.fill").frame(minWidth: 180).padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(picked.isEmpty || ((format == .match || format == .duel) && picked.count < 2) || starting)
        }
        .onAppear {
            preselectHolder()
            // A new game starts from the quiz settings, "no limit" included.
            timer = host.settings.quiz.answerSeconds
            finale = host.settings.quiz.finale
            rounds = min(20, max(3, host.settings.quiz.partyRounds))
        }
    }

    private var holderLine: String {
        guard let h = host.quizHolder else { return say("Pas encore de tenant du titre : le premier choisi défend le titre.") }
        return say("Tenant du titre : \(h.name), \(h.streak) victoire\(h.streak > 1 ? "s" : "") · cagnotte \((h.cagnotte ?? 0).formatted()) pts. Choisissez un challenger.")
    }

    /// The holder is picked first; the challenger is the one added next.
    private func preselectHolder() {
        guard format == .match, picked.isEmpty, let h = host.quizHolder, h.singerIDs.count == 1,
              let id = h.singerIDs.first, host.singers.contains(where: { $0.id == id }) else { return }
        picked = [id]
    }

    private func name(_ id: SingerID) -> String { host.singers.first { $0.id == id }?.name ?? "?" }

    private func toggle(_ id: SingerID) {
        if let i = picked.firstIndex(of: id) {
            picked.remove(at: i)
        } else {
            picked.append(id)
            if picked.count > maxPlayers {
                // The title holder stays: a third pick replaces the challenger.
                if format == .match, (host.quizHolder?.singerIDs ?? []).contains(picked[0]) { picked.remove(at: 1) } else { picked.removeFirst(picked.count - maxPlayers) }
            }
        }
    }

    private func trimPlayers() {
        if picked.count > maxPlayers { picked = Array(picked.suffix(maxPlayers)) }
    }

    private var setup: QuizSetup {
        let singers = picked.compactMap { id in host.singers.first { $0.id == id } }
        var players: [QuizPlayer]
        if team, format == .ensemble, singers.count > 1 {
            players = [QuizPlayer(name: singers.map(\.name).joined(separator: " & "), emoji: singers.first?.emoji, colorHex: singers[0].colorHex,
                                  singerIDs: singers.map(\.id), micSourceID: mics[singers[0].id])]
        } else {
            players = singers.map { QuizPlayer(name: $0.name, emoji: $0.emoji, colorHex: $0.colorHex, singerIDs: [$0.id], micSourceID: mics[$0.id]) }
        }
        if players.isEmpty { players = [] }
        return QuizSetup(format: format, players: players, songID: format == .entrainement ? songID : nil,
                         strictness: strictness, answerSeconds: timer,
                         finale: format == .match || format == .parcours ? finale : nil, partyRounds: format == .ensemble ? rounds : nil)
    }
}

/// The host's view of a running game: what is happening, the controls, and the referee.
struct QuizHostControls: View {
    var host: HostController
    var q: QuizState

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Label(q.format.title, systemImage: q.format.symbol).font(.headline)
                Text(q.phase.title).foregroundStyle(.secondary)
                if let s = q.song { Text("· \(s.title) — \(s.artist)").foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
            }
            HStack(spacing: 10) {
                ForEach(q.players) { p in
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: p.colorHex)).frame(width: 10, height: 10)
                        Text(p.name).bold()
                        if !q.practice { Text("\(q.scores[p.id] ?? 0)").monospacedDigit() }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .glassEffect(q.currentPlayerIDs.contains(p.id) ? .regular.tint(Color(hex: p.colorHex).opacity(0.35)) : .regular, in: .capsule)
                }
            }

            controls

            HStack(spacing: 10) {
                Image(systemName: "person.wave.2.fill").foregroundStyle(.secondary)
                Text(say("Voix d'origine"))
                Slider(value: Binding(get: { q.voiceVolume ?? host.settings.quiz.originalVoice }, set: { host.quizSetVoice($0) }), in: 0...1)
                    .frame(maxWidth: 260)
                Text("\(Int(((q.voiceVolume ?? host.settings.quiz.originalVoice) * 100).rounded())) %").monospacedDigit().frame(width: 48, alignment: .trailing)
                Text(say("coupée juste avant le blanc")).font(.caption).foregroundStyle(.secondary)
            }

            if q.phase == .board, !q.themes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(say("Choisir le thème pour \(q.currentPlayerIDs.first.flatMap(q.player)?.name ?? "le joueur")")).font(.headline)
                    HStack {
                        ForEach(q.themes) { t in
                            Button { host.quizFromMac(.quizChooseTheme(themeID: t.id)) } label: {
                                Label(t.points.map { "\(say(t.name)) · \($0)" } ?? say(t.name), systemImage: t.symbol)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                }
            }
            if q.phase == .songChoice, let songs = q.songChoices {
                VStack(alignment: .leading, spacing: 8) {
                    Text(say("Choisir la chanson pour \(q.currentPlayerIDs.first.flatMap(q.player)?.name ?? "le joueur")")).font(.headline)
                    HStack {
                        ForEach(songs) { s in
                            Button { host.quizFromMac(.quizChooseTheme(themeID: "song-\(s.id)")) } label: { Label("\(s.title) — \(s.artist)", systemImage: "music.note") }
                                .buttonStyle(.glass)
                        }
                    }
                }
            }
            if q.stage == .common, let iso = q.isolatedIDs?.compactMap(q.player), !iso.isEmpty {
                Label(say("\(iso.map(\.name).joined(separator: ", ")) est isolé : sa tablette est masquée."), systemImage: "headphones").foregroundStyle(.secondary)
            }
            if q.stage == .finale {
                Label(say("Cagnotte en jeu : \((q.finaleSecured ?? 0).formatted()) pts sécurisés · palier \(min((q.finaleStep ?? 0) + 1, 5))"), systemImage: "star.circle.fill")
            }
            if q.phase == .finaleOffer {
                HStack {
                    Button(say("Je m'arrête")) { host.quizFromMac(.quizFinale(play: false)) }.buttonStyle(.glass)
                    Button((q.finaleStep ?? 0) >= 5 ? say("Quitte ou double") : say("Je continue")) { host.quizFromMac(.quizFinale(play: true)) }.buttonStyle(.glassProminent)
                }
            }
            if q.blank != nil, [.stopped, .answering, .locked, .suspense, .reveal, .outcome, .playOut].contains(q.phase) {
                referee
            }
            if let r = q.recognition, r.typingOnly {
                Label(say("Reconnaissance vocale indisponible : les joueurs répondent au clavier."), systemImage: "keyboard")
                    .foregroundStyle(.orange)
            } else if let p = q.recognition?.installing {
                ProgressView(say("Téléchargement du modèle de dictée…"), value: p).frame(maxWidth: 360)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if q.paused {
                Button { host.quizFromMac(.quizControl(.resume)) } label: { Label(say("Reprendre"), systemImage: "play.fill") }
            } else {
                Button { host.quizFromMac(.quizControl(.pause)) } label: { Label(say("Pause"), systemImage: "pause.fill") }
            }
            if q.phase.answering {
                Button { host.quizFromMac(.quizLock(playerID: nil)) } label: { Label(say("Valider"), systemImage: "lock.fill") }
            }
            Button { host.quizFromMac(.quizControl(.replay)) } label: { Label(say("Rejouer la manche"), systemImage: "arrow.counterclockwise") }
            Button { host.quizFromMac(.quizControl(.skip)) } label: { Label(say("Passer"), systemImage: "forward.fill") }
            Button { host.quizFromMac(.quizControl(.next)) } label: { Label(say("Suivant"), systemImage: "chevron.right.2") }
                .disabled(![.outcome, .playOut, .gameOver, .intro, .roundIntro, .board, .songChoice].contains(q.phase))
            Spacer()
            Button(role: .destructive) { host.quizFromMac(.quizControl(.end)) } label: { Label(say("Terminer"), systemImage: "stop.fill") }
        }
        .buttonStyle(.glass)
    }

    /// One row per answering player. After the reveal, a click on a word flips its verdict.
    private var referee: some View {
        let ids = q.format == .ensemble ? q.players.map(\.id) : q.currentPlayerIDs
        let canJudge = q.verdicts != nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(say("Arbitre")).font(.headline)
                if canJudge { Text(say("Cliquez un mot pour changer son verdict.")).font(.caption).foregroundStyle(.secondary) }
            }
            if let e = q.expectedWords {
                Text(e.joined(separator: " ")).font(.title3.bold()).foregroundStyle(.orange)
            }
            ForEach(ids, id: \.self) { id in
                let g = q.guesses[id]
                let v = q.verdicts?[id] ?? []
                HStack(spacing: 6) {
                    Text(q.player(id)?.name ?? "?").bold().frame(width: 120, alignment: .leading)
                    ForEach(Array((g?.words ?? []).enumerated()), id: \.offset) { i, w in
                        let verdict: Bool? = v.indices.contains(i) ? v[i] : nil
                        Button {
                            host.quizFromMac(.quizOverride(.init(playerID: id, index: i, correct: !(verdict ?? false))))
                        } label: {
                            Text(w.isEmpty ? "—" : w)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .foregroundStyle(verdict == nil ? Color.primary : Color.black)
                                .background(verdict.map { $0 ? Color(hex: "#7BE07B") : Color(hex: "#FF7A45") } ?? .clear, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .disabled(!canJudge)
                    }
                    if g?.locked == true { Image(systemName: "lock.fill").foregroundStyle(.yellow) }
                }
            }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct QuizResultBanner: View {
    var q: QuizState
    var rematch: (() -> Void)?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "flag.checkered").font(.title2)
            VStack(alignment: .leading) {
                Text(say("Partie terminée")).font(.headline)
                let ranked = q.ranking
                Text(ranked.map { "\($0.name) \(q.scores[$0.id] ?? 0)" }.joined(separator: " · ")).foregroundStyle(.secondary)
                if q.format == .match, let w = q.winnerIDs?.first.flatMap(q.player) {
                    Text("\(w.name) : \(say(q.title ?? "vainqueur"))\(q.stage == .finale ? " · finale \((q.finaleSecured ?? 0).formatted()) pts" : "")").bold()
                }
            }
            Spacer()
            if let rematch { Button(say("Revanche"), action: rematch).buttonStyle(.glassProminent) }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct QuizStatsSection: View {
    var host: HostController
    @State private var stats: QuizStats?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(say("Statistiques")).font(.title2.bold())
            if let s = stats, s.games > 0 {
                HStack(spacing: 16) {
                    StatTile(value: "\(s.games)", label: LocalizedStringKey(say("parties")))
                    StatTile(value: "\(s.bestScore)", label: LocalizedStringKey(s.bestScorer.map { say("meilleur score (\($0))") } ?? say("meilleur score")))
                    StatTile(value: "\(Int((s.wordAccuracy * 100).rounded())) %", label: LocalizedStringKey(say("mots justes")))
                    StatTile(value: "\(s.longestStreak)", label: LocalizedStringKey(s.streakHolder.map { say("plus longue série (\($0))") } ?? say("plus longue série")))
                }
                if let h = s.holderName {
                    HStack(spacing: 16) {
                        StatTile(value: h, label: LocalizedStringKey(say("tenant du titre")))
                        StatTile(value: "\(s.holderWins ?? 0)", label: LocalizedStringKey(say("victoires d'affilée")))
                        StatTile(value: "\((s.holderCagnotte ?? 0).formatted())", label: LocalizedStringKey(say("sa cagnotte (pts)")))
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    RankCard(title: LocalizedStringKey(say("Thèmes préférés")), rows: s.favouriteThemes.map { ($0.name, $0.count, nil) })
                    RankCard(title: LocalizedStringKey(say("Meilleurs joueurs")), rows: s.topPlayers.map { ($0.name, $0.count, $0.colorHex) })
                    if let c = s.cagnottes, !c.isEmpty { RankCard(title: LocalizedStringKey(say("Cagnottes")), rows: c.map { ($0.name, $0.count, nil) }) }
                }
            } else if stats != nil {
                Text(say("Aucune partie pour l'instant.")).foregroundStyle(.secondary)
            }
        }
        .task { stats = await host.quizStats() }
    }
}

/// Wraps its children onto new rows.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}

/// Full-window choice shown while no mode is picked yet.
struct ModePickerOverlay: View {
    var host: HostController

    var body: some View {
        VStack(spacing: 28) {
            Text(say("Ce soir, on joue à quoi ?")).font(.largeTitle.bold())
            HStack(spacing: 24) {
                ForEach(AppMode.allCases, id: \.self) { m in
                    Button { host.setMode(m) } label: {
                        VStack(spacing: 14) {
                            Image(systemName: m.symbol).font(.system(size: 54))
                            Text(m.title).font(.system(size: 30, weight: .black, design: .rounded))
                            Text(m == .karaoke ? say("Toute la bibliothèque, paroles synchronisées") : m == .quiz ? say("Chantez la suite : le quiz des paroles") : say("Relais, battle, blind test : la soirée en équipes"))
                                .multilineTextAlignment(.center)
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .frame(width: 270, height: 240)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 32))
                }
            }
            Text(say("Le premier choix, ici ou sur une tablette, s'applique à tous les écrans.")).font(.callout).foregroundStyle(.secondary)
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }
}
