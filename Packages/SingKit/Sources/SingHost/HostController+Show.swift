#if os(macOS)
import Foundation
import GRDB
import SingCore

/// Songs asked in tonight's blind tests. A night is over after eight quiet hours.
struct ShowNight: Codable, Sendable {
    var at = Date.distantPast
    var songs: [SongID] = []

    func current(_ now: Date = .now) -> Set<SongID> { now.timeIntervalSince(at) < 8 * 3600 ? Set(songs) : [] }
    mutating func add(_ id: SongID, now: Date = .now) {
        songs = Array(current(now).union([id]))
        at = now
    }
}

/// "Le Grand Show": runs the games and the evening in time. The rules live in SingCore/Show.
extension HostController {
    var showInProgress: Bool { show.map { !$0.over } ?? false }

    /// While a blind test question is open no route may tell anything about a song.
    var showHidesSongs: Bool { show.map { $0.state.segment == .blind && [.question, .buzzed].contains($0.state.phase) } ?? false }

    public var showStateForScreens: ShowState? {
        guard mode == .show || showHostsQuiz, let g = show else { return nil }
        return g.screen(relayTime: lyricTime, elapsed: showElapsed)
    }

    /// The Mac's own window acts as a host tablet.
    public func showFromMac(_ message: ClientMessage) {
        Task {
            do {
                try await handleShow(message, from: PadIdentity(padID: "mac", name: "Mac", role: .host))
            } catch let e as ErrorBody {
                lastError = e.message
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: Devices

    func handleShow(_ message: ClientMessage, from pad: PadIdentity) async throws {
        let host = pad.role == .host
        let live = host || settings.privacy.guestsControlLive
        let refusal = ErrorBody(code: "show", message: "Seul un hôte peut faire ça.")
        switch message {
        case .showStart(let setup):
            guard live else { throw refusal }
            try await showStart(setup, pad: pad)
        case .showResume:
            guard live else { throw refusal }
            try showResume()
        case .showJoin(let j):
            guard show != nil else { return }
            let singer = j.singerID.flatMap { id in singers.first { $0.id == id } }
            guard show?.join(j, pad: pad.padID, singer: singer) != nil else { throw ErrorBody(code: "show", message: "Impossible de rejoindre maintenant.") }
            refreshShowMics()
            scheduleBroadcast()
        case .showLeave(let id):
            guard host || show?.state.player(id)?.padID == pad.padID else { throw refusal }
            show?.leave(id)
            scheduleBroadcast()
        case .showTeam(let t):
            guard host || show?.state.player(t.playerID)?.padID == pad.padID else { throw refusal }
            guard let g = show, g.state.phase == .lobby, g.state.team(t.teamID) != nil, let i = g.state.players.firstIndex(where: { $0.id == t.playerID }) else { return }
            show?.state.players[i].teamID = t.teamID
            scheduleBroadcast()
        case .showAnswer(let a):
            guard let id = showPlayer(for: pad, explicit: a.playerID), a.index == nil || a.index == show?.blind?.index else { return }
            showAnswer(id, choice: a.choice)
        case .showBuzz(let b):
            guard let id = showPlayer(for: pad, explicit: b.playerID), b.index == nil || b.index == show?.blind?.index else { return }
            showBuzz(id, at: b.at.map { Date(timeIntervalSince1970: $0 / 1000) })
        case .showJudge(let right):
            guard host else { throw refusal }
            showJudge(right)
        case .showSing(let s):
            guard let singer = show?.blind?.singer, host || show?.state.player(singer)?.padID == pad.padID else { return }
            showSingAnswer = s.yes
        case .showControl(let c):
            guard host || (live && (c == .start || c == .next)) else { throw refusal }
            showControl(c)
        case .showProgram(let e):
            guard host else { throw refusal }
            showEdit(e)
        default:
            break
        }
    }

    /// The player this device answers for: the one it names if it holds it, else its own. The Mac answers for those without a device.
    func showPlayer(for pad: PadIdentity, explicit: String?) -> String? {
        guard let g = show else { return nil }
        if let p = g.state.player(explicit) {
            return p.padID == pad.padID || (p.padID == nil && pad.role == .host) ? p.id : nil
        }
        return explicit == nil ? g.state.players.first { $0.padID == pad.padID }?.id : nil
    }

    func showEdit(_ e: ClientMessage.Show.Edit) {
        guard var ev = show?.evening else { return }
        let playing = show?.state.phase != .scoreboard && show?.state.phase != .lobby
        switch e.action {
        case "move": if let id = e.segmentID, let to = e.toIndex { ev.move(id, to: to, playing: playing) }
        case "remove": if let id = e.segmentID { ev.remove(id, playing: playing) }
        case "replace": if let id = e.segmentID, let k = e.kind { ev.replace(id, with: k, playing: playing) }
        case "add": if let k = e.kind { ev.add(k) }
        default: return
        }
        show?.evening = ev
        if ev.current != nil, !playing { show?.state.segment = ev.current!.kind }
        scheduleBroadcast()
    }

    // MARK: Start, resume, end

    public func showStart(_ setup: ShowSetup, pad: PadIdentity?) async throws {
        guard !setup.players.isEmpty else { throw ErrorBody(code: "show", message: "Ajoutez au moins un joueur.") }
        guard setup.players.count <= 20 else { throw ErrorBody(code: "show", message: "Vingt joueurs au plus.") }
        if setup.kind != .blind, setup.players.count < 2 { throw ErrorBody(code: "show", message: "Il faut au moins deux joueurs.") }
        if setup.kind == .relay, setup.elimination ?? settings.show.relayElimination, setup.players.count < 3 {
            throw ErrorBody(code: "show", message: "L'élimination se joue à trois au moins.")
        }
        if setup.kind == .evening, setup.teams.count < 2 { throw ErrorBody(code: "show", message: "Le Grand Show se joue en équipes : il en faut deux à quatre.") }
        if setup.kind == .blind {
            let pool = await showBlindPool()
            var rng = SeededRandom(seed: 1)
            guard !BlindPlanner.plan(pool, settings: showRules(setup), count: 1, used: showNight.current(), rng: &rng).isEmpty else {
                throw ErrorBody(code: "show", message: "Pas assez de chansons prêtes pour ce blind test : il en faut au moins quatre, pas encore entendues ce soir.")
            }
        } else if setup.kind != .evening, setup.songID == nil, showSongs().isEmpty {
            throw ErrorBody(code: "show", message: "Aucune chanson prête avec des paroles synchronisées.")
        }
        if mode != .show { setMode(.show) }
        guard mode == .show else { throw ErrorBody(code: "show", message: "Le Grand Show commence après cette chanson") }
        if show != nil { showClear() }
        showSuspended = nil
        var game = ShowGame(setup: setup, settings: showRules(setup))
        if let pad, pad.padID != "mac", setup.players.count == 1, game.state.players[0].padID == nil { game.state.players[0].padID = pad.padID }
        show = game
        refreshShowMics()
        audit(pad?.name ?? "Mac", "started Le Grand Show (\(setup.kind.rawValue))")
        showRun { [weak self] in await self?.showPlayAll(lobby: true) }
    }

    /// The show settings with the choices made for this game.
    func showRules(_ setup: ShowSetup) -> ShowSettings {
        var s = settings.show
        if let k = setup.blindKinds, !k.isEmpty { s.blindKinds = k.map(\.rawValue) }
        if let q = setup.questions { s.blindQuestions = max(1, min(50, q)) }
        if let a = setup.answer { s.blindAnswer = a }
        if let m = setup.minutes { s.eveningMinutes = max(15, min(240, m)) }
        if let e = setup.elimination { s.relayElimination = e }
        return s
    }

    public func showResume() throws {
        guard var g = showSuspended else { throw ErrorBody(code: "show", message: "Aucune partie à reprendre.") }
        if mode != .show { setMode(.show) }
        guard mode == .show else { return }
        showSuspended = nil
        g.resume()
        show = g
        refreshShowMics()
        showRun { [weak self] in await self?.showPlayAll(lobby: false) }
    }

    /// Leaving for another mode keeps the game for later.
    func showLeave() {
        guard var g = show else { return }
        let keep = !g.over && g.state.phase != .lobby
        showClear()
        showHostsQuiz = false
        if keep {
            g.suspend()
            showSuspended = g
            saveShow(g)
        }
        scheduleBroadcast()
    }

    /// Stops everything the show does, sound and mics included.
    func showClear() {
        showTask?.cancel()
        showTask = nil
        showSkipWait = nil
        showStopSong()
        showDeck?.stop()
        showStopListening()
        playback.stopQuizLoop(fade: 0.3)
        showPausedAt = nil
        show = nil
    }

    func showRun(_ body: @escaping @MainActor () async -> Void) {
        showTask?.cancel()
        showSkipWait = nil
        lastActivity = .now
        showTask = Task { @MainActor in await body() }
        scheduleBroadcast()
    }

    // MARK: Flow

    func showPhase(_ p: ShowPhase, seconds: Double? = nil) {
        show?.setPhase(p, seconds: seconds)
        scheduleBroadcast()
    }

    /// Waits while the game is paused; "next" ends a skippable wait. False once the flow is over.
    @discardableResult
    func showWait(_ seconds: Double, skippable: Bool = false, until done: (() -> Bool)? = nil) async -> Bool {
        var left = seconds, skipped = false
        if skippable { showSkipWait = { skipped = true } }
        var last = Date.now
        while left > 0, !Task.isCancelled, !skipped, done?() != true {
            try? await Task.sleep(for: .milliseconds(50))
            let now = Date.now
            if show?.state.paused != true { left -= now.timeIntervalSince(last) }
            last = now
        }
        if skippable, !Task.isCancelled { showSkipWait = nil }
        return !Task.isCancelled
    }

    func showPlayAll(lobby: Bool) async {
        guard let g = show else { return }
        if lobby, g.settings.joinSeconds > 0 {
            playback.playQuizLoop(Self.quizURL("quiz-board"), volume: showVolume * 0.5)
            showPhase(.lobby, seconds: g.settings.joinSeconds)
            guard await showWait(g.settings.joinSeconds, skippable: true) else { return }
            playback.stopQuizLoop(fade: 0.8)
        }
        showBindLoneTablet()
        refreshShowMics()
        if g.setup.kind == .evening { await showEvening() } else {
            await showSegment(ShowSegment(id: "s1", kind: g.state.segment))
            guard !Task.isCancelled, show != nil else { return }
            showGameOver()
        }
    }

    /// One connected tablet and players without any: it is passed from hand to hand.
    func showBindLoneTablet() {
        guard var g = show, connectedPads.count == 1, let only = connectedPads.first?.padID else { return }
        for i in g.state.players.indices where g.state.players[i].padID == nil { g.state.players[i].padID = only }
        show = g
    }

    func showGameOver() {
        guard let g = show else { return }
        showSound("quiz-theme")
        showPhase(.gameOver)
        clearShowSnapshot()
        liveBattle = nil
        audit("Mac", "finished Le Grand Show (\(g.setup.kind.rawValue))")
    }

    /// Plays one segment from its title card to its podium. False when it could not be played.
    @discardableResult
    func showSegment(_ s: ShowSegment) async -> Bool {
        guard show != nil else { return false }
        show?.startSegment(s)
        switch s.kind {
        case .relay, .battle, .solo: return await showSingSegment(s)
        case .blind: return await showBlindSegment()
        case .ensemble: return await showQuizSegment()
        }
    }

    func showTitle() async -> Bool {
        showSound("quiz-theme")
        let seconds = show?.settings.titleSeconds ?? 6
        showPhase(.title, seconds: seconds)
        return await showWait(seconds, skippable: true)
    }

    // MARK: Evening

    func showEvening() async {
        guard var g = show else { return }
        if g.evening == nil {
            let pool = await showBlindPool()
            var available: Set<ShowSegmentKind> = []
            if !showSongs().isEmpty { available.formUnion([.relay, .solo]) }
            if g.battleReady(sources: showSources) { available.insert(.battle) }
            var rng = g.rng
            if !BlindPlanner.plan(pool, settings: g.settings, count: 3, used: showNight.current(), rng: &rng).isEmpty { available.insert(.blind) }
            await buildQuizPool()
            if QuizPlanner.eligible(quizPool, settings: settings.quiz).count >= 3 { available.insert(.ensemble) }
            guard !available.isEmpty else {
                showToast("Aucune chanson prête avec des paroles synchronisées.")
                showGameOver()
                return
            }
            let all = g.state.players.allSatisfy { showSources[$0.id] != nil } && !g.state.sharedMic
            g.evening = EveningEngine(segments: ShowProgram.build(minutes: g.settings.eveningMinutes, teams: g.state.teams, available: available, everyoneHasMic: all, rng: &g.rng),
                                      teams: g.state.teams, settings: g.settings)
            show = g
            saveShow(g)
        }
        while !Task.isCancelled, let ev = show?.evening, !ev.over, let next = ev.current {
            show?.state.segment = next.kind
            show?.state.song = nil
            playback.playQuizLoop(Self.quizURL("quiz-board"), volume: showVolume * 0.5)
            showPhase(.scoreboard, seconds: show?.settings.resultSeconds)
            guard await showWait(show?.settings.resultSeconds ?? 12, skippable: true) else { return }
            playback.stopQuizLoop(fade: 0.6)
            refreshShowMics()
            // The host may have changed what comes next meanwhile.
            let singsAll = show?.battleReady(sources: showSources) == true && show?.state.sharedMic == false && show?.state.micless.isEmpty == true
            let players = show?.state.players.map(\.id) ?? []
            let next = show?.evening?.current?.kind
            show?.evening?.makeEveryoneSing(players, finaleSingsAll: next == .relay || (next == .battle && singsAll), relay: !showSongs().isEmpty)
            guard let s = show?.evening?.current else { break }
            let played = await showSegment(s)
            guard !Task.isCancelled, let done = show else { return }
            if played {
                show?.evening?.close(ranking: done.state.teamRanking)
            } else {
                show?.evening?.skip()
            }
            if let g = show { saveShow(g) }
        }
        guard !Task.isCancelled, show != nil else { return }
        showSound("quiz-win")
        showPhase(.ceremony, seconds: 14)
        guard await showWait(14, skippable: true) else { return }
        showGameOver()
    }

    /// "La Suite !" for a few rounds: the quiz takes the screens, then gives them back.
    func showQuizSegment() async -> Bool {
        guard await showTitle(), let g = show else { return false }
        // The party game takes eight players at most: past that, each team shares a tablet.
        let quizPlayers: [QuizPlayer] = g.state.players.count <= 8
            ? g.state.players.map { QuizPlayer(id: $0.id, name: $0.name, emoji: $0.emoji, colorHex: $0.colorHex, singerIDs: [$0.singerID].compactMap { $0 }, padID: $0.padID) }
            : g.state.teams.map { t in QuizPlayer(id: t.id, name: say(t.name), colorHex: t.colorHex, singerIDs: g.state.members(t.id).compactMap(\.singerID), padID: g.state.members(t.id).compactMap(\.padID).first) }
        let kept = quizSuspended, keptRow = quizGameRow
        quizSuspended = nil
        defer { quizSuspended = kept; quizGameRow = kept == nil ? nil : keptRow }
        showHostsQuiz = true
        mode = .quiz
        func back() {
            quiz = nil
            showHostsQuiz = false
            mode = .show
            settings.system.lastMode = AppMode.show.rawValue
            scheduleBroadcast()
        }
        do {
            try await quizStart(QuizSetup(format: .ensemble, players: quizPlayers, partyRounds: g.settings.ensembleRounds), pad: nil)
        } catch {
            guard !Task.isCancelled else { return false }
            back()
            showToast((error as? ErrorBody)?.message ?? error.localizedDescription)
            return false
        }
        while !Task.isCancelled, let q = quiz, q.state.phase != .gameOver { try? await Task.sleep(for: .milliseconds(200)) }
        guard !Task.isCancelled, showHostsQuiz else { return false }
        try? await Task.sleep(for: .seconds(6))
        guard !Task.isCancelled, showHostsQuiz else { return false }
        var points: [String: Int] = [:]
        for (id, score) in quiz?.state.scores ?? [:] {
            for p in g.state.players where p.id == id || (g.state.team(id) != nil && p.teamID == id) { points[p.id] = score }
        }
        back()
        show?.setPoints(points, played: Set(g.state.players.map(\.id)))
        return await showResults()
    }

    /// The podium of a segment. A single game goes straight to its final one.
    func showResults() async -> Bool {
        guard let g = show else { return false }
        guard g.setup.kind == .evening else { return true }
        showSound("quiz-win")
        showPhase(.results, seconds: g.settings.resultSeconds)
        return await showWait(g.settings.resultSeconds, skippable: true)
    }

    // MARK: Controls

    func showTransport(_ c: TransportCommand) {
        switch c {
        case .play: showControl(show?.state.paused == true ? .resume : .start)
        case .pause: showControl(show?.state.paused == true ? .resume : .pause)
        case .skip: showControl(.skip)
        case .restart: showControl(.replay)
        case .stop: showControl(.end)
        }
    }

    func showControl(_ c: ShowCommand) {
        guard let g = show else {
            if c == .start || c == .next, showSuspended != nil { try? showResume() }
            return
        }
        switch c {
        case .start:
            if g.state.phase == .lobby { showSkipWait?() }
        case .next:
            showSkipWait?()
        case .pause:
            guard !g.state.paused, !g.over else { return }
            show?.state.paused = true
            showPausedAt = .now
            if showSinging, nowPlaying.state == .playing { playback.pause(); nowPlaying.state = .paused; syncPosition() }
            showDeck?.pause()
        case .resume:
            guard g.state.paused else { return }
            show?.state.paused = false
            if let at = showPausedAt, let end = g.state.timerEndsAt { show?.state.timerEndsAt = end.addingTimeInterval(Date.now.timeIntervalSince(at)) }
            showPausedAt = nil
            if showSinging, nowPlaying.state == .paused { try? playback.play(); nowPlaying.state = .playing; syncPosition() }
            if g.state.phase != .buzzed { showDeck?.resume() }
        case .skip:
            // On a title or a podium it moves on; on stage it closes what is played, where it stands.
            show?.state.paused = false
            showPausedAt = nil
            if showSinging { showSongOver = true } else if [.question, .buzzed].contains(g.state.phase) { showSkipQuestion() } else { showSkipWait?() }
        case .replay:
            showReplay()
        case .end:
            showClear()
            guard !g.over else { show = g; return }
            show = g
            showHostsQuiz = false
            show?.state.paused = false
            showGameOver()
        }
        scheduleBroadcast()
    }

    /// The segment on stage starts again, without its points.
    func showReplay() {
        guard let g = show, !g.over, g.state.phase != .lobby, g.state.phase != .scoreboard else { return }
        showTask?.cancel()
        showStopSong()
        showDeck?.stop()
        showStopListening()
        show?.state.paused = false
        if g.state.segment == .blind, show?.blind != nil {
            show?.blind?.restart()
            showRun { [weak self] in
                guard let self, await self.showBlindQuestions(), !Task.isCancelled else { return }
                await self.showAfterSegment()
            }
            return
        }
        let s = g.evening?.current ?? ShowSegment(id: "s1", kind: g.state.segment)
        let songID = g.state.song?.id
        showRun { [weak self] in
            guard let self else { return }
            self.showSameSong = songID
            let played = await self.showSegment(s)
            guard !Task.isCancelled else { return }
            await self.showAfterSegment(played: played)
        }
    }

    /// What follows a segment that was started again.
    func showAfterSegment(played: Bool = true) async {
        guard let g = show else { return }
        guard g.setup.kind == .evening else { showGameOver(); return }
        if played { show?.evening?.close(ranking: g.state.teamRanking) } else { show?.evening?.skip() }
        if let g = show { saveShow(g) }
        await showEvening()
    }

    // MARK: Helpers

    var showVolume: Double { (show?.settings.soundsVolume ?? 0.8) * settings.playback.musicVolume }

    func showSound(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "caf") else { return }
        playback.playQuizSound(url, volume: showVolume)
    }

    func showToast(_ text: String) {
        Task { await server?.broadcast(.toast(.init(message: text))) }
    }

    // MARK: Saving

    func saveShow(_ g: ShowGame) {
        var g = g
        if !g.state.suspended { g.suspend() }
        guard let d = try? JSONEncoder().encode(g) else { return }
        let json = String(decoding: d, as: UTF8.self)
        Task { try? await database.writer.write { db in try SettingRecord(key: "showSnapshot", json: json).save(db) } }
    }

    func clearShowSnapshot() {
        Task { try? await database.writer.write { db in _ = try SettingRecord.deleteOne(db, key: "showSnapshot") } }
    }

    func saveShowNight() {
        guard let d = try? JSONEncoder().encode(showNight) else { return }
        let json = String(decoding: d, as: UTF8.self)
        Task { try? await database.writer.write { db in try SettingRecord(key: "showNight", json: json).save(db) } }
    }

    func loadShowMemory() async {
        if let r = try? await database.writer.read({ try SettingRecord.fetchOne($0, key: "showNight") }), let n = try? JSONDecoder().decode(ShowNight.self, from: Data(r.json.utf8)) { showNight = n }
        guard let r = try? await database.writer.read({ try SettingRecord.fetchOne($0, key: "showSnapshot") }) else { return }
        if let g = try? JSONDecoder().decode(ShowGame.self, from: Data(r.json.utf8)) { showSuspended = g } else { clearShowSnapshot() }
    }

    // MARK: Library

    public func showLibrary() async -> ShowLibrary {
        let pool = await showBlindPool()
        var ready: [String: Int] = [:]
        var all = settings.show
        all.blindKinds = BlindKind.allCases.map(\.rawValue)
        for c in pool { for k in BlindPlanner.kinds(for: c, settings: all) { ready[k.rawValue, default: 0] += 1 } }
        return ShowLibrary(ready: ready, songs: pool.count, preparing: await separation.preparingStems)
    }
}

extension ShowGame {
    /// A battle needs two people heard on mics of their own, from two teams when there are teams.
    func battleReady(sources: [String: String]) -> Bool {
        let ids = Self.singers(state.players, sources: sources)
        let who = state.players.filter { ids.contains($0.id) }
        return who.count >= 2 && (state.teams.isEmpty || Set(who.map(\.teamID)).count >= 2)
    }

    /// Players with a mic nobody else uses; the first of those sharing one keeps it.
    static func singers(_ players: [ShowPlayer], sources: [String: String]) -> Set<String> {
        var used = Set<String>()
        return Set(players.compactMap { p in sources[p.id].flatMap { used.insert($0).inserted ? p.id : nil } })
    }
}
#endif
