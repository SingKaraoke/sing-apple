#if !os(tvOS)
import SingCore
import SwiftUI

/// Setting up a game of the show, the same on the Mac and on the tablets.
public struct ShowSetupForm: View {
    var singers: [Singer]
    var me: SingerID?
    var pad: String?
    var settings: ShowSettings
    var library: ShowLibrary?
    var resumable: Bool
    var enabled: Bool
    /// Songs for "pick a song", by what is typed.
    var search: (String) async -> [SongSummary]
    var send: (ClientMessage) -> Void
    @State private var kind: ShowKind = .relay
    @State private var picked: [SingerID] = []
    @State private var teamCount = 0
    @State private var teamOf: [SingerID: String] = [:]
    @State private var elimination = false
    @State private var kinds: Set<BlindKind> = Set(BlindKind.allCases)
    @State private var answer: BlindAnswerMode = .choices
    @State private var questions = 10
    @State private var minutes = 60
    @State private var song: SongSummary?
    @State private var query = ""
    @State private var results: [SongSummary] = []
    @State private var seeded = false

    public init(singers: [Singer], me: SingerID?, pad: String?, settings: ShowSettings, library: ShowLibrary?, resumable: Bool, enabled: Bool, search: @escaping (String) async -> [SongSummary], send: @escaping (ClientMessage) -> Void) {
        self.singers = singers
        self.me = me
        self.pad = pad
        self.settings = settings
        self.library = library
        self.resumable = resumable
        self.enabled = enabled
        self.search = search
        self.send = send
    }

    private var teams: [ShowTeam] { Array(ShowTeam.presets.prefix(teamCount)) }
    private var need: Int { kind == .blind ? 1 : kind == .relay && elimination ? 3 : 2 }
    private var ready: Bool { enabled && picked.count >= need && (kind != .evening || teamCount >= 2) && (kind != .blind || !kinds.isEmpty) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if resumable {
                HStack {
                    Label(say("Une partie est en pause"), systemImage: "pause.circle.fill").font(.headline)
                    Spacer()
                    Button(say("Reprendre")) { send(.showResume) }.buttonStyle(.glassProminent).disabled(!enabled)
                }
                .padding(16).background(ShowLook.gold.opacity(0.2), in: RoundedRectangle(cornerRadius: 22))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14)], spacing: 14) {
                ForEach(ShowKind.allCases, id: \.self) { k in
                    Button { withAnimation(.snappy) { kind = k; if k == .evening, teamCount < 2 { teamCount = 2 } } } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(systemName: k.symbol).font(.title.bold())
                            Text(k.title).font(.title2.weight(.black))
                            Text(k.subtitle).font(.subheadline.weight(.medium)).opacity(0.8).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                        .padding(18)
                        .foregroundStyle(kind == k ? ShowLook.ink : k.color)
                        .background(kind == k ? k.color : k.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(kind == k ? .isSelected : [])
                }
            }
            players
            options
            Button { start() } label: { Label(say("C'est parti"), systemImage: "play.fill").font(.title2.weight(.black)).frame(maxWidth: 420).padding(.vertical, 8) }
                .buttonStyle(.glassProminent).tint(kind.color).foregroundStyle(ShowLook.ink).disabled(!ready)
            if !ready {
                Text(!enabled ? say("Seul un hôte peut lancer une partie.") : picked.count < need ? say("Choisissez au moins \(need) joueurs.") : say("Choisissez au moins une épreuve."))
                    .font(.callout.bold()).foregroundStyle(ShowLook.gold)
            }
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            if let me, singers.contains(where: { $0.id == me }) { picked = [me] }
            elimination = settings.relayElimination
            kinds = Set(settings.kinds)
            answer = settings.blindAnswer
            questions = settings.blindQuestions
            minutes = settings.eveningMinutes
        }
    }

    private var players: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(say("Qui joue ?")).font(.title3.weight(.black))
                Text("\(picked.count)").font(.title3.weight(.black)).foregroundStyle(picked.count >= need ? ShowLook.green : .secondary)
                Spacer()
                Picker(say("Équipes"), selection: $teamCount) {
                    if kind != .evening { Text(say("Chacun pour soi")).tag(0) }
                    ForEach(2...4, id: \.self) { Text(say("\($0) équipes")).tag($0) }
                }
                .pickerStyle(.menu)
                .onChange(of: teamCount) { _, n in teamOf = teamOf.filter { t in ShowTeam.presets.prefix(n).contains { $0.id == t.value } } }
            }
            FlowRow(spacing: 8, lineSpacing: 8, leading: true) {
                ForEach(singers.filter { $0.isGuest != true || $0.id == me }) { s in chip(s) }
            }
            if teamCount > 0 {
                HStack {
                    Text(say("Touchez encore un joueur pour choisir son équipe ; les autres sont tirés au sort.")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { withAnimation { teamOf = [:] } } label: { Label(say("Tout au hasard"), systemImage: "shuffle") }.buttonStyle(.glass)
                }
            }
            Text(kind == .blind ? say("Les téléphones peuvent rejoindre avec le QR code de la TV, sans rien installer.") : say("Pour chanter, chacun allume le micro de sa tablette dans l'application. Un navigateur ne peut que regarder."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func chip(_ s: Singer) -> some View {
        let on = picked.contains(s.id)
        let team = teams.first { $0.id == teamOf[s.id] }
        return Button { withAnimation(.snappy) { tap(s.id) } } label: {
            HStack(spacing: 8) {
                Text(s.emoji ?? String(s.name.prefix(1))).font(.headline.weight(.black)).foregroundStyle(ShowLook.ink).frame(width: 30, height: 30).background(Color(hex: s.colorHex), in: .circle)
                Text(s.name).fontWeight(.bold)
                if on, teamCount > 0 { Image(systemName: team == nil ? "questionmark" : "flag.fill").font(.caption.bold()) }
            }
            .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
            .foregroundStyle(on ? ShowLook.ink : .primary)
            .background(on ? (team.map { Color(hex: $0.colorHex) } ?? .white.opacity(0.92)) : .gray.opacity(0.22), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Off, on, then each team in turn.
    private func tap(_ id: SingerID) {
        guard picked.contains(id) else { if picked.count < 20 { picked.append(id) }; return }
        let i = teams.firstIndex { $0.id == teamOf[id] }.map { $0 + 1 } ?? 0
        if i < teams.count { teamOf[id] = teams[i].id } else { teamOf[id] = nil; picked.removeAll { $0 == id } }
    }

    @ViewBuilder private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch kind {
            case .relay:
                Toggle(say("Élimination : le moins juste sort à chaque tour"), isOn: $elimination)
                songPicker
            case .battle:
                songPicker
            case .blind:
                FlowRow(spacing: 8, lineSpacing: 8, leading: true) {
                    ForEach(BlindKind.allCases, id: \.self) { k in
                        let on = kinds.contains(k), n = library?.ready[k.rawValue]
                        Button { if on { kinds.remove(k) } else { kinds.insert(k) } } label: {
                            HStack(spacing: 8) {
                                Image(systemName: k.symbol)
                                Text(k.title).fontWeight(.bold)
                                if let n { Text("\(n)").monospacedDigit().opacity(0.65) }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .foregroundStyle(on ? ShowLook.ink : .primary)
                            .background(on ? ShowLook.violet : .gray.opacity(0.22), in: .capsule)
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                if let l = library, (l.ready[BlindKind.layers.rawValue] ?? 0) < l.songs {
                    Text(say("Couche par couche : \(l.ready[BlindKind.layers.rawValue] ?? 0) chansons prêtes sur \(l.songs). Le Mac prépare les autres la nuit.")).font(.caption).foregroundStyle(.secondary)
                }
                Picker(say("Réponses"), selection: $answer) {
                    Text(say("Quatre choix")).tag(BlindAnswerMode.choices)
                    Text(say("Buzzer")).tag(BlindAnswerMode.buzzer)
                }
                .pickerStyle(.segmented).frame(maxWidth: 360)
                Stepper(say("\(questions) questions"), value: $questions, in: 3...30).frame(maxWidth: 360)
            case .evening:
                Picker(say("Durée"), selection: $minutes) {
                    ForEach([30, 60, 90], id: \.self) { Text(say("\($0) minutes")).tag($0) }
                    if ![30, 60, 90].contains(minutes) { Text(say("\(minutes) minutes")).tag(minutes) }
                }
                .pickerStyle(.segmented).frame(maxWidth: 420)
                Text(say("Le programme se compose tout seul ; vous pouvez le changer entre deux épreuves.")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var songPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(say("Chercher une chanson (vide = au hasard)"), text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 420)
                if let song {
                    Button { self.song = nil } label: { Label("\(song.title) · \(song.artist)", systemImage: "xmark.circle.fill").lineLimit(1) }.buttonStyle(.glass)
                }
            }
            ForEach(results.prefix(5)) { s in
                Button { song = s; query = "" } label: { HStack { Text(s.title).bold(); Text(s.artist).foregroundStyle(.secondary) } }.buttonStyle(.plain)
            }
        }
        .task(id: query) {
            guard !query.isEmpty else { results = []; return }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            results = await search(query).filter { $0.readiness == .ready && ($0.lyricsKind ?? .plain) >= .line }
        }
    }

    private func start() {
        let people = picked.compactMap { id in singers.first { $0.id == id } }.map { s in
            ShowPlayer(name: s.name, emoji: s.emoji, colorHex: s.colorHex, singerID: s.id, padID: s.id == me ? pad : nil, teamID: teamOf[s.id])
        }
        send(.showStart(ShowSetup(kind: kind, players: people, teams: teams, songID: kind == .relay || kind == .battle ? song?.id : nil,
                                  elimination: kind == .relay ? elimination : nil, blindKinds: kind == .blind ? BlindKind.allCases.filter(kinds.contains) : nil,
                                  questions: kind == .blind ? questions : nil, answer: kind == .blind || kind == .evening ? answer : nil, minutes: kind == .evening ? minutes : nil)))
    }
}

/// What the host can do while a game runs, and the evening's programme.
public struct ShowHostPanel: View {
    var s: ShowState
    var programme: Bool
    var send: (ClientMessage) -> Void

    public init(s: ShowState, programme: Bool = true, send: @escaping (ClientMessage) -> Void) {
        self.s = s
        self.programme = programme
        self.send = send
    }

    @State private var ending = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                if s.phase == .lobby {
                    button(.start, "Commencer", "play.fill", prominent: true)
                } else {
                    button(s.paused ? .resume : .pause, s.paused ? "Reprendre" : "Pause", s.paused ? "play.fill" : "pause.fill")
                    if [.title, .results, .scoreboard, .ceremony, .reveal].contains(s.phase) { button(.next, "Suivant", "chevron.right.2", prominent: true) } else { button(.skip, "Passer", "forward.fill") }
                    if s.phase != .scoreboard, s.phase != .ceremony { button(.replay, "Recommencer", "arrow.counterclockwise") }
                }
                Spacer(minLength: 0)
                Button(role: .destructive) { ending = true } label: { Label(say("Terminer"), systemImage: "stop.fill") }
                    .confirmationDialog(say("Terminer la partie ?"), isPresented: $ending) {
                        Button(say("Terminer"), role: .destructive) { send(.showControl(.end)) }
                    }
            }
            .buttonStyle(.glass)
            if s.phase == .buzzed, s.blind?.aloud == true {
                HStack(spacing: 14) {
                    Text(say("\(s.player(s.blind?.buzzed)?.name ?? "") a-t-il raison ?")).font(.headline)
                    Button { send(.showJudge(right: true)) } label: { Label(say("Juste"), systemImage: "checkmark").font(.title3.bold()) }.buttonStyle(.glassProminent).tint(ShowLook.green)
                    Button { send(.showJudge(right: false)) } label: { Label(say("Faux"), systemImage: "xmark").font(.title3.bold()) }.buttonStyle(.glassProminent).tint(ShowLook.wrong)
                }
            }
            if programme, let e = s.evening { list(e) }
        }
    }

    private func button(_ c: ShowCommand, _ title: String, _ symbol: String, prominent: Bool = false) -> some View {
        Button { send(.showControl(c)) } label: { Label(say(title), systemImage: symbol).fontWeight(prominent ? .black : .semibold) }
    }

    private func list(_ e: ShowEveningState) -> some View {
        let playing = s.phase != .scoreboard
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(say("Le programme")).font(.headline)
                Spacer()
                Menu {
                    ForEach(ShowSegmentKind.allCases, id: \.self) { k in Button { send(.showProgram(.init(action: "add", kind: k))) } label: { Label(k.title, systemImage: k.symbol) } }
                } label: { Label(say("Ajouter"), systemImage: "plus") }
                    .fixedSize()
            }
            ForEach(Array(e.segments.enumerated()), id: \.element.id) { i, seg in
                let free = i > e.index || (i == e.index && !playing)
                HStack(spacing: 12) {
                    Image(systemName: seg.done ? (seg.skipped ? "forward.fill" : "checkmark") : seg.kind.symbol).font(.callout.bold()).foregroundStyle(ShowLook.ink)
                        .frame(width: 34, height: 34).background(seg.kind.color, in: .circle)
                    Text(seg.kind.title).fontWeight(i == e.index ? .black : .semibold)
                    if let t = s.team(seg.teamID) { Text(say(t.name)).font(.caption.bold()).foregroundStyle(Color(hex: t.colorHex)) }
                    if seg.finale { Text("×2").font(.headline.weight(.black)).foregroundStyle(ShowLook.gold) }
                    Spacer()
                    if free {
                        Button { send(.showProgram(.init(action: "move", segmentID: seg.id, toIndex: i - 1))) } label: { Image(systemName: "chevron.up") }.disabled(i <= e.index + (playing ? 1 : 0)).accessibilityLabel(say("Monter"))
                        Button { send(.showProgram(.init(action: "move", segmentID: seg.id, toIndex: i + 1))) } label: { Image(systemName: "chevron.down") }.disabled(i == e.segments.count - 1).accessibilityLabel(say("Descendre"))
                        Menu {
                            ForEach(ShowSegmentKind.allCases, id: \.self) { k in Button { send(.showProgram(.init(action: "replace", segmentID: seg.id, kind: k))) } label: { Label(k.title, systemImage: k.symbol) } }
                            Divider()
                            Button(role: .destructive) { send(.showProgram(.init(action: "remove", segmentID: seg.id))) } label: { Label(say("Retirer"), systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis") }.fixedSize().accessibilityLabel(say("Changer"))
                    }
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 5).padding(.horizontal, 10)
                .background(i == e.index ? seg.kind.color.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 16))
                .opacity(seg.done ? 0.5 : 1)
            }
        }
    }
}

/// Every rule of the show, on the Mac and the host tablets.
public struct ShowSettingsSections: View {
    @Binding var show: ShowSettings

    public init(show: Binding<ShowSettings>) { _show = show }

    public var body: some View {
        Section(say("Le Grand Show")) {
            Picker(say("Difficulté du chant"), selection: $show.difficulty) {
                Text(say("Facile")).tag("easy")
                Text(say("Normale")).tag("normal")
                Text(say("Difficile")).tag("hard")
            }
            Stepper(say("Prendre sa place : \(Int(show.joinSeconds)) s"), value: $show.joinSeconds, in: 0...120, step: 5)
            Stepper(say("Résultats à l'écran : \(Int(show.resultSeconds)) s"), value: $show.resultSeconds, in: 4...60, step: 2)
            Stepper(say("Titre de chaque épreuve : \(Int(show.titleSeconds)) s"), value: $show.titleSeconds, in: 2...20)
            VStack(alignment: .leading) {
                Text(say("Volume des sons du show : \(Int(show.soundsVolume * 100)) %"))
                Slider(value: $show.soundsVolume, in: 0...1)
            }
        }
        Section(say("Le Relais")) {
            Stepper(say("Au moins \(show.relayMinLines) ligne\(show.relayMinLines > 1 ? "s" : "") par passage"), value: Binding(get: { show.relayMinLines }, set: { show.relayMinLines = $0; show.relayMaxLines = max($0, show.relayMaxLines) }), in: 1...6)
            Stepper(say("Au plus \(show.relayMaxLines) ligne\(show.relayMaxLines > 1 ? "s" : "") par passage"), value: Binding(get: { show.relayMaxLines }, set: { show.relayMaxLines = $0; show.relayMinLines = min($0, show.relayMinLines) }), in: 1...8)
            Stepper(say("Prévenir \(Int(show.relayAnnounceSeconds)) s avant"), value: $show.relayAnnounceSeconds, in: 1...8)
            Stepper(say("Micro ouvert \(show.relayGateMs) ms autour du passage"), value: $show.relayGateMs, in: 0...1000, step: 50)
            Stepper(say("\(show.relayLives) vie\(show.relayLives > 1 ? "s" : "")"), value: $show.relayLives, in: 1...9)
            Toggle(say("Élimination : le moins juste sort à chaque tour"), isOn: $show.relayElimination)
        }
        Section(say("Blind test")) {
            ForEach(BlindKind.allCases, id: \.self) { k in
                Toggle(isOn: Binding(get: { show.blindKinds.contains(k.rawValue) }, set: { on in
                    let next = BlindKind.allCases.map(\.rawValue).filter { $0 == k.rawValue ? on : show.blindKinds.contains($0) }
                    // At least one kind stays on.
                    if !next.isEmpty { show.blindKinds = next }
                })) { Label(k.title, systemImage: k.symbol) }
            }
            Stepper(say("\(show.blindQuestions) questions"), value: $show.blindQuestions, in: 3...30)
            Picker(say("Réponses"), selection: $show.blindAnswer) {
                Text(say("Quatre choix")).tag(BlindAnswerMode.choices)
                Text(say("Buzzer")).tag(BlindAnswerMode.buzzer)
            }
            Toggle(say("Après un buzz, répondre à voix haute : l'hôte juge"), isOn: $show.buzzerAloud)
            Stepper(say("\(Int(show.answerSeconds)) s pour répondre"), value: $show.answerSeconds, in: 5...60, step: 5)
            Stepper(say("\(Int(show.buzzSeconds)) s après un buzz"), value: $show.buzzSeconds, in: 3...30)
            Stepper(say("Une couche toutes les \(Int(show.layerSeconds)) s"), value: $show.layerSeconds, in: 2...15)
            ForEach(0..<4, id: \.self) { i in
                Stepper(say("Couche \(i + 1) : \(show.layerPoints[safe: i] ?? 0) points"), value: Binding(get: { show.layerPoints[safe: i] ?? 0 }, set: { v in var p = show.layerPoints; while p.count < 4 { p.append(0) }; p[i] = v; show.layerPoints = p }), in: 0...2000, step: 100)
            }
            Stepper(say("Riff de \(Int(show.riffSeconds)) s"), value: $show.riffSeconds, in: 2...6)
            Stepper(say("Intro de \(Int(show.introSeconds)) s"), value: $show.introSeconds, in: 3...20)
            Stepper(say("Voix de souris : +\(show.heliumSemitones) demi-tons"), value: $show.heliumSemitones, in: 4...12)
            VStack(alignment: .leading) {
                Text(say("Musique derrière la voix de souris : \(Int((show.heliumBacking * 100).rounded())) %"))
                Slider(value: $show.heliumBacking, in: 0...1, step: 0.05)
            }
            Stepper(say("Jusqu'à \(show.missingWordsMax) mot\(show.missingWordsMax > 1 ? "s" : "") manquant\(show.missingWordsMax > 1 ? "s" : "")"), value: $show.missingWordsMax, in: 1...3)
            Stepper(say("Bonus de série : \(show.streakBonus) points"), value: $show.streakBonus, in: 0...500, step: 50)
            Toggle(say("Chanter la suite pour doubler"), isOn: $show.singToDouble)
        }
        Section(say("La soirée en équipes")) {
            Stepper(say("\(show.eveningMinutes) minutes"), value: $show.eveningMinutes, in: 30...180, step: 15)
            ForEach(0..<4, id: \.self) { i in
                Stepper(say("Place \(i + 1) : \(show.rankPoints[safe: i] ?? 0) points de show"), value: Binding(get: { show.rankPoints[safe: i] ?? 0 }, set: { v in var p = show.rankPoints; while p.count < 4 { p.append(0) }; p[i] = v; show.rankPoints = p }), in: 0...50)
            }
            Toggle(say("La finale compte double"), isOn: $show.finaleDouble)
            Stepper(say("Blind test de la soirée : \(show.eveningQuestions) questions"), value: $show.eveningQuestions, in: 1...20)
            Stepper(say("La Suite ! : \(show.ensembleRounds) manches"), value: $show.ensembleRounds, in: 1...10)
        }
    }
}
#endif
