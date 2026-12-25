#if os(macOS)
import Foundation
import GRDB
import SingCore

/// "La Suite !": runs the quiz in time on the Mac. The rules live in `QuizEngine`; this drives the music,
/// the sounds, the recognizers and the saving, and answers the pads.
extension HostController {
    // MARK: Mode

    /// Switches between karaoke and the quiz. Leaving a game keeps it for "Reprendre la partie".
    public func setMode(_ m: AppMode) {
        if settings.system.lastMode != m.rawValue { settings.system.lastMode = m.rawValue }
        // The evening's "La Suite !" segment ends when someone asks for the show again.
        if m == .show, showHostsQuiz { quizEndNow(save: true); quiz?.setPhase(.gameOver); scheduleBroadcast(); return }
        guard mode != m else { return }
        if m != .karaoke {
            if mode == .quiz { quizLeave() }
            if mode == .show { showLeave() }
            let busy = [.playing, .paused, .countdown, .preparing].contains(nowPlaying.state)
            if busy, settings.quiz.switchAfterSong, nowPlaying.state == .playing {
                quizSwitchPending = true
                pendingMode = m
                if mode == nil { mode = .karaoke }
                Task { await server?.broadcast(.toast(.init(message: m == .show ? "Le Grand Show commence après cette chanson" : "La Suite ! commence après cette chanson"))) }
                scheduleBroadcast()
                return
            }
            mode = m
            lastActivity = .now
            // A song still loading must not start under the quiz.
            if nowPlaying.state != .playing { playGeneration += 1 }
            if busy { Task { await fadeOutKaraoke() } }
            playback.stopCue(fade: 0.6)
            quizSound("quiz-theme")
        } else {
            quizSwitchPending = false
            let inEvening = showHostsQuiz
            quizLeave()
            if inEvening || mode == .show { showLeave() }
            mode = m
        }
        scheduleBroadcast()
    }

    /// The karaoke song fades out over 1.5 s and goes back to the top of the queue, untouched.
    func fadeOutKaraoke() async {
        let entry = nowPlaying.entry
        await playback.fadeOutAndStop(1.5)
        // Even when someone went straight back to karaoke: the song has faded out, so it waits on top of the queue
        // instead of staying on stage in silence. Another song started meanwhile is left alone.
        guard nowPlaying.entry?.id == entry?.id else { return }
        stopPlayback()
        if let entry, !queue.entries.contains(where: { $0.id == entry.id }) {
            try? queue.add(entry, playNext: true)
            persistQueue()
        }
        scheduleBroadcast()
    }

    /// Called when a karaoke song ends while the quiz waits for it.
    func quizSwitchAfterSongIfPending() {
        guard quizSwitchPending else { return }
        quizSwitchPending = false
        let hold = max(7, settings.tv.resultSeconds)
        Task {
            try? await Task.sleep(for: .seconds(hold))
            if self.mode != self.pendingMode { self.setMode(self.pendingMode) }
        }
    }

    func quizLeave() {
        quizTask?.cancel()
        quizTask = nil
        stopQuizListeners()
        playback.stopQuizLoop(fade: 0.4)
        if quizOwnsPlayback { playback.stop(); quizOwnsPlayback = false }
        guard var q = quiz else { return }
        if let closed = q.closeShownRound() {
            saveQuizRounds(closed.logs, q)
            if closed.next == .gameOver {
                quiz = q
                finishQuizGame(q)
                quiz = nil
                return
            }
        }
        if q.state.phase != .gameOver {
            q.suspend()
            quizSuspended = q
            saveQuizSnapshot(q)
        }
        quiz = nil
    }

    /// The Mac's own window acts as a host tablet.
    public func quizFromMac(_ message: ClientMessage) {
        Task {
            do {
                try await handleQuiz(message, from: PadIdentity(padID: "mac", name: "Mac", role: .host))
            } catch let e as ErrorBody {
                lastError = e.message
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: Pads

    func handleQuiz(_ message: ClientMessage, from pad: PadIdentity) async throws {
        let host = pad.role == .host
        let live = host || settings.privacy.guestsControlLive
        switch message {
        case .setMode(let m):
            guard live else { throw QueueError.notAllowed }
            setMode(m)
        case .quizStart(let setup):
            guard live else { throw QueueError.notAllowed }
            try await quizStart(setup, pad: pad)
        case .quizResume:
            guard live else { throw QueueError.notAllowed }
            try quizResume()
        case .quizChooseTheme(let id):
            guard let q = quiz, q.state.phase == .board || q.state.phase == .songChoice else { return }
            guard host || q.state.currentPlayerIDs.contains(where: { q.state.player($0)?.padID == pad.padID || q.state.player($0)?.padID == nil }) else {
                throw ErrorBody(code: "quiz", message: q.state.phase == .board ? "C'est au joueur de choisir le thème." : "C'est au joueur de choisir la chanson.")
            }
            // A song is picked with the same message, its id prefixed by "song-".
            if q.state.phase == .songChoice, id.hasPrefix("song-"), let songID = SongID(id.dropFirst(5)) {
                quizChooseSong(songID)
            } else {
                quizChooseTheme(id)
            }
        case .quizGuess(let g):
            let id = try quizPlayer(for: pad, explicit: g.playerID)
            quiz?.guess(id, words: g.words)
            quizTyped(id)
        case .quizEditWord(let e):
            let id = try quizPlayer(for: pad, explicit: e.playerID)
            quiz?.editWord(id, index: e.index, text: e.text)
            quizTyped(id)
        case .quizResing(let p):
            let id = try quizPlayer(for: pad, explicit: p)
            quizResing(id)
        case .quizLock(let p):
            if p == nil, host, quiz?.state.currentPlayerIDs.count ?? 0 > 1 || quizPlayerOrNil(for: pad) == nil {
                quizLockAll()
            } else {
                quizLock(try quizPlayer(for: pad, explicit: p))
            }
        case .quizJoker(let j):
            let id = try quizPlayer(for: pad, explicit: j.playerID)
            quizJoker(id, j.kind)
        case .quizFinale(let play):
            guard let q = quiz, q.state.phase == .finaleOffer, let id = q.state.currentPlayerIDs.first else { return }
            guard host || q.state.player(id)?.padID == pad.padID || q.state.player(id)?.padID == nil else { throw QueueError.notAllowed }
            quizFinale(play: play)
        case .quizOverride(let o):
            guard host else { throw ErrorBody(code: "quiz", message: "Seul un hôte peut arbitrer.") }
            quizOverride(o.playerID, index: o.index, correct: o.correct)
        case .quizControl(let c):
            guard host || (c == .next && live) else { throw ErrorBody(code: "quiz", message: "Seul un hôte peut faire ça.") }
            quizControl(c)
        case .quizClaim(let id):
            if quiz?.claim(id, padID: pad.padID) == true { scheduleBroadcast() }
        case .quizVoice(let v):
            quizSetVoice(v)
        default:
            break
        }
    }

    func quizPlayerOrNil(for pad: PadIdentity) -> String? {
        guard let q = quiz else { return nil }
        return q.state.currentPlayerIDs.first { q.state.player($0)?.padID == pad.padID }
    }

    /// The player this pad answers for: its own, a free one, or (for a host) the one playing.
    func quizPlayer(for pad: PadIdentity, explicit: String?) throws -> String {
        guard let q = quiz else { throw ErrorBody(code: "quiz", message: "Aucune partie en cours.") }
        if let id = explicit {
            guard let p = q.state.player(id) else { throw ErrorBody(code: "quiz", message: "Joueur inconnu.") }
            if p.padID == nil || p.padID == pad.padID || pad.role == .host { return id }
            throw ErrorBody(code: "quiz", message: "Ce n'est pas à cette tablette de répondre.")
        }
        let current = q.state.currentPlayerIDs
        if let own = current.first(where: { q.state.player($0)?.padID == pad.padID }) { return own }
        if pad.role == .host, current.count == 1 { return current[0] }
        let free = current.filter { q.state.player($0)?.padID == nil }
        if free.count == 1 { return free[0] }
        throw ErrorBody(code: "quiz", message: "Ce n'est pas à cette tablette de répondre.")
    }

    // MARK: Start, resume, end

    public func quizStart(_ incoming: QuizSetup, pad: PadIdentity?) async throws {
        var setup = incoming
        guard !setup.players.isEmpty else { throw ErrorBody(code: "quiz", message: "Ajoutez au moins un joueur.") }
        switch setup.format {
        case .match:
            guard setup.players.count >= 2 else { throw ErrorBody(code: "quiz", message: "Le Match se joue à deux : le tenant du titre et un challenger.") }
            setup.players = Array(setup.players.prefix(2))
        case .duel:
            guard setup.players.count >= 2 else { throw ErrorBody(code: "quiz", message: "Un duel se joue à deux.") }
            setup.players = Array(setup.players.prefix(2))
        case .parcours, .entrainement:
            setup.players = Array(setup.players.prefix(1))
        case .ensemble:
            break
        }
        // Started from the Mac, the player stays free: the tablet that sings takes them.
        if let pad, pad.padID != "mac", setup.players.count == 1, setup.players[0].padID == nil { setup.players[0].padID = pad.padID }
        // A single tablet in the room is handed from player to player. The party game needs one each, its answers being secret.
        if setup.format != .ensemble, connectedPads.count == 1, let only = connectedPads.first?.padID {
            for i in setup.players.indices where setup.players[i].padID == nil { setup.players[i].padID = only }
        }
        if mode != .quiz { setMode(.quiz) }
        await buildQuizPool()
        let eligible = QuizPlanner.eligible(quizPool, settings: settings.quiz)
        let needed = setup.format == .match ? QuizEngine.matchSongs : setup.format == .entrainement ? 1 : 2
        guard eligible.count >= needed else {
            throw ErrorBody(code: "quiz", message: "Pas assez de chansons pour La Suite ! : il en faut \(needed) au moins, prêtes (voix séparée), avec des paroles synchronisées mot à mot et de plus de 2 minutes.")
        }
        if quiz != nil { quizEndNow(save: true) }
        if let old = quizSuspended { quizAbandon(old) }
        quizSuspended = nil
        let engine = QuizEngine(setup: setup, settings: settings.quiz, champion: quizChampion, banks: quizBanks)
        quiz = engine
        quizGameRow = await insertQuizGame(engine)
        audit(pad?.name ?? "Mac", "started a La Suite ! game (\(setup.format.rawValue))")
        scheduleBroadcast()
        let first = setup.songID.flatMap { id in quizPool.first { $0.song.id == id } }
        quizRun { [weak self] in
            guard let self else { return }
            await self.quizIntro()
            if let first { await self.quizStartSong(first) } else { await self.quizAdvance(self.quiz?.needsBoard == true ? .board : .newSong) }
        }
    }

    public func quizResume() throws {
        guard var q = quizSuspended else { throw ErrorBody(code: "quiz", message: "Aucune partie à reprendre.") }
        if mode != .quiz { setMode(.quiz) }
        quizSuspended = nil
        let next = q.resume()
        quizThemeSongs = q.themeSongs ?? [:]
        quiz = q
        clearQuizSnapshot(q)
        scheduleBroadcast()
        quizRun { [weak self] in
            guard let self else { return }
            await self.buildQuizPool()
            if self.quizGameRow == nil { self.quizGameRow = await self.quizGameRowID(q.state.gameID) }
            if next == .newSong, let id = q.sharedSong, let same = self.quizPool.first(where: { $0.song.id == id }) {
                await self.quizStartSong(same)
            } else {
                await self.quizAdvance(next)
            }
        }
    }

    func quizEndNow(save: Bool) {
        quizTask?.cancel()
        stopQuizListeners()
        playback.stopQuizLoop(fade: 0.3)
        if quizOwnsPlayback { playback.stop(); quizOwnsPlayback = false }
        guard var q = quiz else { return }
        if q.state.phase != .gameOver {
            q.end()
            quiz = q
        }
        if save { finishQuizGame(q) }
    }

    /// Runs the game's flow; a new flow cancels the previous one.
    func quizRun(_ body: @escaping @MainActor () async -> Void) {
        quizTask?.cancel()
        quizSkipWait = nil
        quizTask = Task { @MainActor in await body() }
    }

    func quizAdvance(_ next: QuizNext) async {
        guard !Task.isCancelled else { return }
        switch next {
        case .board: quizShowBoard()
        case .newSong:
            await quizStageTitle()
            await quizNewSong()
        case .nextBlank:
            await quizStageTitle()
            await quizNextBlank()
        case .songChoice:
            await quizStageTitle()
            quizOfferFinaleSongs()
        case .finaleOffer:
            playback.playQuizLoop(Self.quizURL("quiz-board"), volume: quizVolume * 0.6)
            scheduleBroadcast()
        case .gameOver: quizGameOver()
        }
    }

    // MARK: Flow

    func quizIntro() async {
        quiz?.setPhase(.intro)
        quizSound("quiz-theme")
        scheduleBroadcast()
        await quizWait(7, skippable: true)
    }

    /// The title holder kept between games.
    public var quizHolder: QuizChampion? { quizChampion }

    /// The title card between the parts of a match: who plays the shared song, the finale.
    func quizStageTitle() async {
        guard quiz?.state.phase == .roundIntro else { return }
        quizSound(quiz?.state.event?.kind == "bell" ? "quiz-bell" : "quiz-theme")
        scheduleBroadcast()
        await quizWait(5, skippable: true)
    }

    func quizShowBoard() {
        guard var q = quiz else { return }
        // The match board keeps the themes not picked yet.
        if q.format == .match, !q.state.themes.isEmpty {
            q.showBoard(q.state.themes)
            quiz = q
            playback.playQuizLoop(Self.quizURL("quiz-board"), volume: quizVolume * 0.6)
            scheduleBroadcast()
            return
        }
        let pool = QuizPlanner.eligible(quizPool, settings: q.settings)
        var rng = q.rng
        func board(_ used: Set<SongID>) -> [QuizThemeChoice] {
            q.format == .parcours
                ? QuizPlanner.themes(pool, players: q.state.players, used: used, rng: &rng)
                : QuizPlanner.matchBoard(pool, players: q.state.players, used: used, rng: &rng)
        }
        // A small library: songs already heard come back rather than ending the run halfway.
        var choices = board(Set(q.usedSongIDs))
        if choices.isEmpty { choices = board(Set(q.usedSongIDs.suffix(1))) }
        q.rng = rng
        guard !choices.isEmpty else {
            quiz = q
            quizToast("Plus de chansons disponibles : fin de la partie")
            quizEndNow(save: true)
            scheduleBroadcast()
            return
        }
        quizThemeSongs = Dictionary(uniqueKeysWithValues: choices.map { ($0.theme.id, $0.songIDs) })
        q.themeSongs = quizThemeSongs
        q.showBoard(choices.map(\.theme))
        quiz = q
        playback.playQuizLoop(Self.quizURL("quiz-board"), volume: quizVolume * 0.6)
        scheduleBroadcast()
    }

    /// A theme picked: two of its songs are offered, titles shown.
    func quizChooseTheme(_ id: String) {
        guard var q = quiz, q.chooseTheme(id) else { return }
        if q.format == .parcours {
            // The parcours plays one song of the theme straight away.
            let songs = quizTwoSongs(from: quizThemeSongs[id] ?? [], q: &q)
            quiz = q
            scheduleBroadcast()
            guard let song = songs.first else { quizShowBoard(); return }
            quizRun { [weak self] in await self?.quizStartSong(song) }
            return
        }
        let songs = quizTwoSongs(from: quizThemeSongs[id] ?? [], q: &q)
        quiz = q
        guard !songs.isEmpty else { quizToast("Plus de chansons pour ce thème"); quizEndNow(save: true); scheduleBroadcast(); return }
        quiz?.offerSongs(songs.map(quizSong))
        scheduleBroadcast()
    }

    /// Two songs that have a usable blank for the round; songs already played only when nothing else is left.
    func quizTwoSongs(from ids: [SongID], q: inout QuizEngine) -> [QuizCandidate] {
        let pool = QuizPlanner.eligible(quizPool, settings: q.settings)
        var rng = q.rng
        var picked: [QuizCandidate] = []
        // The finale prefers a song that carries every step; failing that, one that starts it (another follows).
        var passes = [(used: false, partial: false), (used: true, partial: false)]
        if q.stage == .finale { passes += [(false, true), (true, true)] }
        for (allowUsed, partial) in passes {
            var used = Set(q.usedSongIDs).union(picked.map(\.song.id))
            if allowUsed { used = Set(picked.map(\.song.id)) }
            for _ in 0..<40 where picked.count < 2 {
                guard let c = QuizPlanner.pickSong(from: ids.isEmpty ? pool.map(\.song.id) : ids, pool: pool, level: q.roundLevel, used: used, rng: &rng) else { break }
                used.insert(c.song.id)
                if !quizPlans(for: c, q: q, partial: partial).isEmpty { picked.append(c) }
            }
            if picked.count >= 2 { break }
        }
        q.rng = rng
        return picked
    }

    func quizSong(_ c: QuizCandidate) -> QuizSong {
        QuizSong(id: c.song.id, title: c.song.title, artist: c.song.artist, year: c.song.year, hasArtwork: c.song.hasArtwork, palette: c.song.palette)
    }

    func quizChooseSong(_ id: SongID) {
        guard quiz?.chooseSong(id) != nil, let c = quizPool.first(where: { $0.song.id == id }) else { return }
        scheduleBroadcast()
        quizRun { [weak self] in await self?.quizStartSong(c) }
    }

    /// The finale: two songs, titles shown, that can carry every step left.
    func quizOfferFinaleSongs() {
        guard var q = quiz else { return }
        let songs = quizTwoSongs(from: [], q: &q)
        quiz = q
        guard !songs.isEmpty else { quizToast("Aucune chanson ne convient pour la finale"); quizEndNow(save: true); scheduleBroadcast(); return }
        quiz?.offerSongs(songs.map(quizSong))
        playback.playQuizLoop(Self.quizURL("quiz-board"), volume: quizVolume * 0.6)
        scheduleBroadcast()
    }

    /// The blanks a song gives for the round about to be played; empty when it has none that fit.
    func quizPlans(for c: QuizCandidate, q: QuizEngine, partial: Bool = false) -> [QuizBlankPlan] {
        let duration = Double(c.song.durationMs) / 1000
        let lead = q.settings.leadInSeconds
        switch q.stage {
        case .common?:
            return QuizPlanner.segments(in: c.lyrics, duration: duration, leadIn: lead, maxWords: q.settings.commonMaxWords)
        case .finale?:
            let from = q.state.finaleStep ?? 0
            let last = q.settings.doubleOrNothing ? QuizEngine.finaleSteps.count : QuizEngine.finaleSteps.count - 1
            let ranges = (from...max(from, last)).map(QuizEngine.stepWords)
            let plans = QuizPlanner.blanks(in: c.lyrics, duration: duration, ranges: ranges, leadIn: lead)
            // The steps must all fit in the song; the double or nothing may go without.
            return partial || plans.count >= min(ranges.count, QuizEngine.finaleSteps.count - from) ? plans : []
        default:
            if q.format == .duel {
                // Both players of a pair sing the same number of words, in the same song.
                let counts = Array(repeating: q.state.duelWords ?? 3, count: q.duelBlanks)
                let plans = QuizPlanner.blanks(in: c.lyrics, duration: duration, counts: counts, leadIn: lead)
                return plans.count == counts.count ? plans : []
            }
            let prefer: Bool? = q.format == .entrainement ? nil : (q.state.inFinale ? false : (q.roundLevel ?? 30) < 30)
            var rng = SeededRandom(seed: UInt64(c.song.id) &+ UInt64(q.state.round))
            return QuizPlanner.blank(in: c.lyrics, duration: duration, words: q.wordRange, leadIn: lead, preferRepeated: prefer, rng: &rng).map { [$0] } ?? []
        }
    }

    func quizNewSong(attempt: Int = 0) async {
        guard var q = quiz, attempt < 8 else { quizToast("Aucune chanson ne convient : fin de la partie"); quizEndNow(save: true); scheduleBroadcast(); return }
        let pool = QuizPlanner.eligible(quizPool, settings: q.settings)
        let ids = pool.map(\.song.id)
        var rng = q.rng
        let level = q.state.inFinale ? 100 : (q.roundLevel ?? 20)
        var song = QuizPlanner.pickSong(from: ids, pool: pool, level: level, used: Set(q.usedSongIDs), rng: &rng)
        if song == nil {
            // A game goes to its end: with nothing new left, a song already heard comes back, but not the last one.
            song = QuizPlanner.pickSong(from: ids.filter { $0 != q.state.song?.id }, pool: pool, level: level, used: [], rng: &rng)
        }
        q.rng = rng
        quiz = q
        guard let song else { quizToast("Toutes les chansons ont été jouées : fin de la partie"); quizEndNow(save: true); scheduleBroadcast(); return }
        await quizStartSong(song, attempt: attempt)
    }

    func quizStartSong(_ c: QuizCandidate, attempt: Int = 0) async {
        guard var q = quiz else { return }
        var plans = quizPlans(for: c, q: q)
        if plans.isEmpty, q.stage == .finale { plans = quizPlans(for: c, q: q, partial: true) }
        guard !plans.isEmpty, let record = try? await library.song(c.song.id) else {
            q.markUsed(c.song.id)
            quiz = q
            await quizNewSong(attempt: attempt + 1)
            return
        }
        playback.stopQuizLoop(fade: 0.6)
        quizBlanks = plans
        quizBlankIndex = 0
        quizBlankBase = q.stage == .finale ? q.state.finaleStep ?? 0 : 0
        quizLyrics = c.lyrics
        quizSongRecord = record
        if q.stage == .common { q.setSegments(plans.map(\.words.count)) }
        q.revealSong(quizSong(c))
        quiz = q
        scheduleBroadcast()
        // The language comes from the lyrics themselves; the stored one only breaks a tie.
        let language = QuizJudge.detectLanguage(c.lyrics.lines.prefix(60).map(\.text).joined(separator: "\n"), hint: c.language)
        quizSongLanguage = language
        quizStartRecognition(language)
        await quizWait(3.2)
        await quizPlayRound()
    }

    /// The next line of the shared song, or the next finale step, in the song already loaded.
    func quizNextBlank() async {
        guard let q = quiz else { return }
        if q.format == .duel {
            await quizWait(2.5, skippable: true)
            guard !Task.isCancelled else { return }
            let words = q.state.duelWords ?? 3
            var ready = quizSongRecord != nil && quizLyrics != nil && quizBlanks.indices.contains(quizBlankIndex)
            if ready, let lyrics = quizLyrics, let record = quizSongRecord,
               q.duelBlanks == 2 || quizBlanks[safe: quizBlankIndex + 1]?.words.count != words {
                // A new pair (or a skipped blank): the next lines of the same song, at the size now asked.
                let played = Array(quizBlanks[...quizBlankIndex])
                let more = QuizPlanner.blanks(in: lyrics, duration: Double(record.durationMs) / 1000, counts: Array(repeating: words, count: q.duelBlanks),
                                              leadIn: q.settings.leadInSeconds, played: played)
                quizBlanks = played + more
                ready = more.count == q.duelBlanks
            }
            quizBlankIndex += 1
            if ready {
                quiz?.setPhase(.songReveal)
                scheduleBroadcast()
                await quizWait(1.2)
                await quizPlayRound()
            } else {
                quiz?.suddenDeath()
                scheduleBroadcast()
                await quizNewSong()
            }
            return
        }
        let index = q.stage == .finale ? (q.state.finaleStep ?? 0) - quizBlankBase : (q.state.segment ?? quizBlankIndex + 1)
        guard quizSongRecord != nil, quizBlanks.indices.contains(index) else {
            // Out of blanks in this song: the finale goes on in another one.
            if q.stage == .finale { quizOfferFinaleSongs() } else { await quizNewSong() }
            return
        }
        quizBlankIndex = index
        if q.state.phase != .songReveal { quiz?.setPhase(.songReveal) }
        scheduleBroadcast()
        await quizWait(q.stage == .common && index > 0 ? 0.6 : 1.5)
        await quizPlayRound()
    }

    var quizLanguage: String? { quizSongLanguage }

    /// Plays from the lead-in to the blank, then stops on it.
    func quizPlayRound() async {
        // Stopped while the song was being introduced: the game must not start again by itself.
        guard !Task.isCancelled, quiz != nil, quizBlanks.indices.contains(quizBlankIndex), let record = quizSongRecord, let lyrics = quizLyrics else { return }
        let plan = quizBlanks[quizBlankIndex]
        do {
            try playback.load(instrumental: paths.instrumental(record.audioHash), vocals: paths.vocals(record.audioHash))
        } catch {
            quizToast("Impossible de lire \(record.title)")
            quiz?.markUsed(record.id ?? 0)
            await quizNewSong()
            return
        }
        quizOwnsPlayback = true
        // A replay asked as the last answer was locked belongs to that round.
        quizReplayPending = false
        playback.keyShift = 0
        playback.tempo = 1
        playback.guideVocal = QuizEngine.voiceLevel(quizVoice, at: plan.playFrom, blankStart: plan.startTime)
        playback.normalization = settings.playback.normalizeLoudness ? await loudnessGain(record, stems: true) : 1
        guard !Task.isCancelled else { return }
        quiz?.beginRound(blank: plan, lyrics: lyrics, language: quizLanguage)
        syncMicEngine()
        do { try playback.play(from: plan.playFrom) } catch {
            lastError = "Audio output error: \(error.localizedDescription)"
            logError("quiz play: \(error.localizedDescription)")
        }
        if let r = playback.lastRepair { logError("song chain repaired: \(r)"); playback.lastRepair = nil }
        quizSetClock(running: true)
        scheduleBroadcast()
        let before = lyrics.lines.indices.contains(plan.firstLine - 1) ? lyrics.lines[plan.firstLine - 1].start : plan.startTime - 4
        var warmed = false
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(25))
            guard let q = quiz else { return }
            if q.state.paused { continue }
            let t = lyricTime
            quizApplyVoice(blankStart: plan.startTime)
            if !warmed, t >= plan.startTime - 8 {
                warmed = true
                await quizWarmListeners()
            }
            if q.state.phase == .playing, t >= min(before, plan.startTime - 1.5) {
                quiz?.setPhase(.approach)
                scheduleBroadcast()
            }
            if t >= plan.startTime - 0.1 || !playback.isPlaying { break }
        }
        guard !Task.isCancelled else { return }
        if !warmed { await quizWarmListeners() }
        await quizStopOnBlank()
    }

    /// The original singers' level chosen for this game.
    var quizVoice: Double { quiz?.state.voiceVolume ?? settings.quiz.originalVoice }

    /// The players change how loud the original singers are; heard at once, faded before the blank.
    public func quizSetVoice(_ v: Double) {
        guard quiz != nil else { return }
        quiz?.setVoice(v)
        if quizOwnsPlayback, let q = quiz, [.songReveal, .playing, .approach].contains(q.state.phase), quizBlanks.indices.contains(quizBlankIndex) {
            playback.guideVocal = QuizEngine.voiceLevel(quizVoice, at: lyricTime, blankStart: quizBlanks[quizBlankIndex].startTime)
        } else if quizOwnsPlayback, quiz?.state.phase == .playOut {
            playback.guideVocal = quizVoice
        }
        scheduleBroadcast()
    }

    /// Follows the song towards the blank: the voice fades out just before its first word.
    func quizApplyVoice(blankStart: TimeInterval) {
        let level = QuizEngine.voiceLevel(quizVoice, at: lyricTime, blankStart: blankStart)
        if abs(level - playback.guideVocal) > 0.005 { playback.guideVocal = level }
    }

    func quizStopOnBlank() async {
        quiz?.stop()
        quizSound("quiz-stop")
        // Each tablet starts the round with its own empty answer, not the last round's words.
        for id in quiz?.state.currentPlayerIDs ?? [] { quizSendTranscript(id, force: true) }
        scheduleBroadcast()
        let tape = settings.quiz.tapeStop
        await playback.haltSong(tape: tape, duration: tape ? 0.4 : 0.3)
        quizSetClock(running: false)
        quizListen(reset: true)
        await quizWait(0.6)
        quiz?.startAnswering()
        scheduleBroadcast()
        await quizAwaitLocks()
    }

    /// Waits for every answer to be locked, the timer, or a replay joker.
    func quizAwaitLocks() async {
        var alone: Date?
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            guard let q = quiz else { return }
            if q.state.paused { continue }
            if q.allLocked { break }
            // Everyone who can answer has: a player without a tablet nor a mic does not hold the room.
            if q.format == .ensemble, quizOnlyAbsentLeft(q) {
                if alone == nil { alone = .now }
                if let since = alone, Date.now.timeIntervalSince(since) > 10 { quizLockAll(); break }
            } else {
                alone = nil
            }
            if quizReplayPending {
                quizReplayPending = false
                await quizReplayBeforeBlank()
                continue
            }
            if let end = q.state.timerEndsAt, Date.now >= end {
                quiz?.lockAll()
                quizSound("quiz-lock")
                break
            }
        }
        guard !Task.isCancelled else { return }
        await quizRevealRound()
    }

    /// Someone has answered, and those left have no connected tablet nor any mic.
    func quizOnlyAbsentLeft(_ q: QuizEngine) -> Bool {
        let left = q.state.currentPlayerIDs.filter { q.state.guesses[$0]?.locked != true }
        guard !left.isEmpty, left.count < q.state.currentPlayerIDs.count else { return false }
        return left.allSatisfy { id in
            let pad = q.state.player(id)?.padID
            return quizListeners[id] == nil && !connectedPads.contains { $0.padID == pad }
        }
    }

    /// The "réécoute" joker: the 15 seconds before the blank, then the stop again.
    func quizReplayBeforeBlank() async {
        guard quizBlanks.indices.contains(quizBlankIndex) else { return }
        let plan = quizBlanks[quizBlankIndex]
        // Whoever typed their answer keeps it: only the mics that were on listen again.
        quizReplayListening = Set((quiz?.state.listening ?? [:]).filter(\.value).keys)
        quizMuteListeners()
        quiz?.replayMusic(true)
        playback.guideVocal = QuizEngine.voiceLevel(quizVoice, at: plan.startTime - 15, blankStart: plan.startTime)
        try? playback.play(from: max(0, plan.startTime - 15))
        quizSetClock(running: true)
        scheduleBroadcast()
        while !Task.isCancelled, quiz?.state.paused == true || playback.isPlaying, lyricTime < plan.startTime - 0.1 {
            try? await Task.sleep(for: .milliseconds(25))
            if quiz?.state.paused == true { continue }
            quizApplyVoice(blankStart: plan.startTime)
        }
        guard !Task.isCancelled else { return }
        await playback.haltSong(tape: settings.quiz.tapeStop, duration: 0.3)
        quizSetClock(running: false)
        quiz?.replayMusic(false)
        quizListen(reset: false, only: quizReplayListening)
        quizReplayListening = []
        scheduleBroadcast()
    }

    func quizRevealRound() async {
        stopQuizListeners()
        quiz?.beginSuspense()
        playback.playQuizLoop(Self.quizURL("quiz-suspense"), volume: quizVolume * 0.8)
        scheduleBroadcast()
        var rng = quiz?.rng ?? SeededRandom(seed: 1)
        let wait = 2 + rng.unit() * 3
        quiz?.rng = rng
        await quizWait(wait)
        guard !Task.isCancelled, quiz != nil else { return }
        playback.stopQuizLoop(fade: 0.3)
        quiz?.reveal()
        scheduleBroadcast()
        let count = quiz?.revealLimit ?? 0
        if settings.quiz.revealPace == .suspense {
            let schedule = QuizEngine.revealSchedule(count: count)
            for i in 0..<count {
                await quizWait(schedule.beforeEach[i])
                guard !Task.isCancelled, let q = quiz else { return }
                quiz?.revealNextWord()
                let right = q.state.currentPlayerIDs.contains { q.state.verdicts?[$0]?[safe: i] == true }
                quizSound(right ? "quiz-word-right" : "quiz-word-wrong")
                scheduleBroadcast()
            }
            // The last word stays on screen before the result replaces the slots.
            await quizWait(schedule.holdLast)
        } else {
            await quizWait(1.2)
        }
        guard !Task.isCancelled, let q = quiz else { return }
        quiz?.outcome()
        guard let done = quiz else { return }
        let id = done.state.currentPlayerIDs.first ?? ""
        let won = done.state.currentPlayerIDs.contains { done.isRight($0) }
        switch done.stage {
        case .common?:
            if done.state.bellRang == true {
                quizSound("quiz-bell")
            } else if won, (done.state.segment ?? 0) + 1 < (done.state.segmentWords?.count ?? 0) {
                // A line sung right: straight on to the next one.
                scheduleBroadcast()
                await quizWait(1.2)
                quizCloseRound()
                return
            } else {
                quizSound(won ? "quiz-win" : "quiz-miss")
            }
            scheduleBroadcast()
            await quizWait(4)
            guard !Task.isCancelled else { return }
            quizCloseRound()
            return
        case .finale?:
            let lastStep = (done.state.finaleStep ?? 0) >= QuizEngine.finaleSteps.count - 1
            quizSound(won ? (lastStep ? "quiz-win" : "quiz-step") : "quiz-miss")
            scheduleBroadcast()
            await quizWait(won && !lastStep ? 2.5 : 4)
            guard !Task.isCancelled else { return }
            if won && !lastStep { quizCloseRound(); return }
            _ = id
        default:
            quizSound(won ? "quiz-win" : "quiz-miss")
            scheduleBroadcast()
            await quizWait(4)
        }
        await quizPlayOut()
    }

    /// The music comes back with the original voice so everyone hears what came next.
    func quizPlayOut() async {
        guard quizBlanks.indices.contains(quizBlankIndex), let lyrics = quizLyrics else { return }
        let plan = quizBlanks[quizBlankIndex]
        let seconds = settings.quiz.playOutSeconds
        quiz?.showFullLyrics(lyrics.lines.filter { $0.end > plan.playFrom - 0.5 && $0.start < plan.startTime + seconds + 4 })
        quiz?.playOut()
        // The voice comes back with the answer.
        playback.guideVocal = quizVoice
        try? playback.play(from: max(0, plan.startTime - 2))
        quizSetClock(running: true)
        scheduleBroadcast()
        await quizWait(seconds, skippable: true)
        guard !Task.isCancelled else { return }
        await playback.fadeOutAndStop(1.5)
        quizSetClock(running: false)
        quizCloseRound()
    }

    func quizCloseRound() {
        guard var q = quiz else { return }
        let logs = q.pendingLogs
        let next = q.next()
        quiz = q
        saveQuizRounds(logs, q)
        var snapshot = q
        snapshot.suspend()
        saveQuizSnapshot(snapshot)
        scheduleBroadcast()
        quizRun { [weak self] in await self?.quizAdvance(next) }
    }

    /// The song ran out while the quiz was playing it.
    func quizSongEnded() {
        quizSetClock(running: false)
    }

    func quizGameOver() {
        stopQuizListeners()
        playback.stopQuizLoop(fade: 0.5)
        if quizOwnsPlayback { playback.stop(); quizOwnsPlayback = false }
        quizSound("quiz-theme")
        if let q = quiz { finishQuizGame(q) }
        scheduleBroadcast()
    }

    func quizFinale(play: Bool) {
        guard var q = quiz else { return }
        let next = q.finaleChoice(play: play)
        quiz = q
        playback.stopQuizLoop(fade: 0.5)
        scheduleBroadcast()
        quizRun { [weak self] in await self?.quizAdvance(next) }
    }

    // MARK: Answers

    func quizLock(_ id: String) {
        guard quiz?.state.guesses[id]?.locked == false else { return }
        quiz?.lock(id)
        quizListeners[id]?.mute()
        quizSendTranscript(id, force: true)
        quizSound("quiz-lock")
        scheduleBroadcast()
    }

    func quizLockAll() {
        quiz?.lockAll()
        quizMuteListeners()
        quizSound("quiz-lock")
        scheduleBroadcast()
    }

    /// Typing takes over from the mic for that player until "Rechanter".
    func quizTyped(_ id: String) {
        quizListeners[id]?.mute()
        quizReplayListening.remove(id)
        quizPausedListening.remove(id)
        quiz?.setListening(id, false)
        quizSendTranscript(id, force: true)
        scheduleBroadcast()
    }

    func quizResing(_ id: String) {
        guard quiz?.resing(id) == true else { return }
        if let l = quizListeners[id] {
            l.listen()
            quiz?.setListening(id, true)
        }
        quizSendTranscript(id, force: true)
        scheduleBroadcast()
    }

    func quizJoker(_ id: String, _ kind: QuizJokerKind) {
        guard let effect = quiz?.useJoker(id, kind) else { return }
        if effect == .replay { quizReplayPending = true }
        quizSendTranscript(id, force: true)
        scheduleBroadcast()
    }

    func quizOverride(_ id: String, index: Int, correct: Bool) {
        guard quiz?.override(id, index: index, correct: correct) == true else { return }
        audit("Arbitre", "flipped word \(index + 1) to \(correct ? "right" : "wrong")")
        scheduleBroadcast()
    }

    func quizControl(_ c: QuizCommand) {
        guard var q = quiz else {
            if c == .next, quizSuspended != nil { try? quizResume() }
            return
        }
        switch c {
        case .pause:
            q.pause(true)
            quiz = q
            if playback.isPlaying { quizPausedAt = playback.position; playback.pause() }
            // Nobody answers during the pause, not even by accident.
            for (id, on) in q.state.listening where on { quizPausedListening.insert(id); quizListeners[id]?.mute(); quiz?.setListening(id, false) }
            quizSetClock(running: false)
        case .resume:
            q.pause(false)
            quiz = q
            if let at = quizPausedAt { try? playback.play(from: at); quizPausedAt = nil; quizSetClock(running: true) }
            for id in quizPausedListening where q.state.guesses[id]?.locked == false { quizListeners[id]?.resume(); quiz?.setListening(id, true) }
            quizPausedListening = []
        case .skip:
            // Outside a round there is nothing to drop: a title card just goes by, a choice stays with the player.
            guard q.roundRunning else { quizSkipWait?(); return }
            q.pause(false)
            quizPausedAt = nil
            quizPausedListening = []
            stopQuizListeners()
            if quizOwnsPlayback { playback.pause() }
            playback.stopQuizLoop(fade: 0.3)
            let next = q.skipRound()
            quiz = q
            quizRun { [weak self] in await self?.quizAdvance(next == .nextBlank ? .nextBlank : next) }
        case .replay:
            guard q.state.song != nil, ![.board, .intro, .gameOver, .finaleOffer, .songChoice, .roundIntro].contains(q.state.phase) else { return }
            stopQuizListeners()
            if quizOwnsPlayback { playback.pause() }
            playback.stopQuizLoop(fade: 0.3)
            q.replayRound()
            quiz = q
            quizRun { [weak self] in
                await self?.quizWait(2)
                await self?.quizPlayRound()
            }
        case .end:
            quizEndNow(save: false)
            quiz?.setPhase(.gameOver)
            quizGameOver()
        case .next:
            switch q.state.phase {
            case .gameOver:
                // After a parcours, its player challenges the title holder in a duel.
                if q.state.challengeAvailable == true, let c = q.state.champion, let p = q.state.players.first {
                    let holder = QuizPlayer(id: c.playerID, name: c.name, colorHex: c.colorHex ?? QuizPlayer.palette[2], singerIDs: c.singerIDs)
                    Task { try? await quizStart(QuizSetup(format: .duel, players: [holder, p]), pad: nil) }
                }
            case .board:
                if let t = q.state.themes.randomElement() { quizChooseTheme(t.id) }
            case .songChoice:
                if let s = q.state.songChoices?.randomElement() { quizChooseSong(s.id) }
            default:
                quizSkipWait?()
            }
        }
        scheduleBroadcast()
    }

    // MARK: Listening

    func quizSource(for p: QuizPlayer, macTaken: inout Bool) -> String? {
        if let s = p.micSourceID { return s }
        if let pad = p.padID, mic.phones.devices.contains(where: { $0.padID == pad }) { return "phone-\(pad)" }
        if !macTaken, mic.isRunning, mic.usesMacMic {
            macTaken = true
            return "input-any"
        }
        return nil
    }

    func quizWarmListeners() async {
        // The song's language may still be installing: wait for it rather than listen in the last song's language.
        await quizRecognitionTask?.value
        guard let q = quiz, let engine = quizRecognizer, quizRecognitionLanguage == quizSongLanguage, let lyrics = quizLyrics else { return }
        stopQuizListeners()
        let vocabulary = Array(Set(lyrics.lines.flatMap { QuizPlanner.words(of: $0) })).sorted()
        var macTaken = false
        for id in q.state.currentPlayerIDs {
            guard let p = q.state.player(id), let source = quizSource(for: p, macTaken: &macTaken) else { continue }
            let l = QuizListener(playerID: id, sourceID: source, taps: mic.phones.dry)
            l.onWords = { [weak self] words in self?.quizHeard(id, words) }
            quizListeners[id] = l
            try? await l.warmUp(engine: engine, vocabulary: vocabulary)
        }
    }

    func quizListen(reset: Bool, only: Set<String>? = nil) {
        guard let q = quiz else { return }
        for id in q.state.currentPlayerIDs where q.state.guesses[id]?.locked == false && only?.contains(id) != false {
            guard let l = quizListeners[id] else { continue }
            if reset { l.listen() } else { l.resume() }
            quiz?.setListening(id, true)
        }
    }

    func quizMuteListeners() {
        for (id, l) in quizListeners {
            l.mute()
            quiz?.setListening(id, false)
        }
    }

    func stopQuizListeners() {
        for (id, l) in quizListeners {
            l.stop()
            quiz?.setListening(id, false)
        }
        quizListeners = [:]
        mic.phones.dry.removeAll()
    }

    func quizHeard(_ id: String, _ words: [String]) {
        guard quiz?.state.guesses[id]?.locked == false, quiz?.state.listening[id] == true else { return }
        quiz?.transcript(id, words: words)
        quizSendTranscript(id, force: false)
        if Date.now.timeIntervalSince(quizLastStateSend) > 0.25 {
            quizLastStateSend = .now
            scheduleBroadcast()
        }
    }

    /// Up to 8 times a second; in the party game only to the player's own tablet, so answers stay secret.
    func quizSendTranscript(_ id: String, force: Bool) {
        guard let q = quiz, let g = q.state.guesses[id] else { return }
        let last = quizLastTranscript[id] ?? .distantPast
        guard force || Date.now.timeIntervalSince(last) >= 0.125 else { return }
        quizLastTranscript[id] = .now
        let msg = ServerMessage.quizTranscript(QuizTranscript(playerID: id, words: g.words, final: g.locked))
        let pad = q.format == .ensemble ? q.state.player(id)?.padID : nil
        if q.format == .ensemble, pad == nil { return }
        Task { await server?.broadcast(msg, to: pad) }
    }

    /// Readies recognition in the song's language; listeners wait for it.
    func quizStartRecognition(_ language: String) {
        guard language != quizRecognitionLanguage || quizRecognizer == nil else {
            quiz?.setRecognition(QuizRecognition(available: true, locale: quizLocale?.identifier ?? language))
            return
        }
        quizRecognitionTask = Task { await self.quizPrepareRecognition(language) }
    }

    func quizPrepareRecognition(_ language: String) async {
        quizRecognizer = nil
        quizRecognitionLanguage = nil
        quiz?.setRecognition(QuizRecognition(available: false, locale: language, installing: 0))
        scheduleBroadcast()
        let engine = await QuizListener.prepare(language: language) { [weak self] p in
            Task { @MainActor [weak self] in
                guard let self, self.quiz?.state.recognition?.installing != nil else { return }
                self.quiz?.setRecognition(QuizRecognition(available: false, locale: language, installing: p))
                if Date.now.timeIntervalSince(self.quizLastStateSend) > 0.5 { self.quizLastStateSend = .now; self.scheduleBroadcast() }
            }
        }
        quizRecognizer = engine
        quizRecognitionLanguage = language
        quizLocale = engine?.locale
        quiz?.setRecognition(QuizRecognition(available: engine != nil, locale: engine?.locale.identifier ?? language, typingOnly: engine == nil))
        if engine == nil { quizToast("La reconnaissance vocale ne gère pas cette langue sur ce Mac : réponses au clavier") }
        scheduleBroadcast()
    }

    // MARK: Helpers

    static func quizURL(_ name: String) -> URL { Bundle.main.url(forResource: name, withExtension: "caf") ?? URL(fileURLWithPath: "/dev/null") }

    var quizVolume: Double { settings.quiz.soundsVolume * settings.playback.musicVolume }

    func quizSound(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "caf") else { return }
        playback.playQuizSound(url, volume: quizVolume)
    }

    func quizToast(_ text: String) {
        Task { await server?.broadcast(.toast(.init(message: text))) }
    }

    func quizSetClock(running: Bool) {
        quiz?.setClock(QuizClock(positionMs: Int(lyricTime * 1000), at: .now, running: running))
    }

    /// Waits while the game is paused; "next" from the host ends a skippable wait.
    func quizWait(_ seconds: Double, skippable: Bool = false) async {
        var left = seconds
        var skipped = false
        if skippable { quizSkipWait = { skipped = true } }
        defer { if skippable { quizSkipWait = nil } }
        while left > 0, !Task.isCancelled, !skipped {
            try? await Task.sleep(for: .milliseconds(100))
            if quiz?.state.paused == true { continue }
            left -= 0.1
        }
    }

    /// The state screens get: in the party game the guesses stay hidden until the reveal.
    public var quizStateForScreens: QuizState? {
        guard mode == .quiz, var s = quiz?.state else { return nil }
        if s.format == .ensemble, s.expectedWords == nil {
            for (id, g) in s.guesses { s.guesses[id]?.words = g.words.map { $0.isEmpty ? "" : "•" } }
        }
        return s
    }

    // MARK: Library

    func buildQuizPool() async {
        let lastQuiz: [SongID: Date] = (try? await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT songId, MAX(at) at FROM quizRound WHERE songId IS NOT NULL GROUP BY songId")
                .reduce(into: [SongID: Date]()) { $0[$1["songId"]] = $1["at"] }
        }) ?? [:]
        let sid = session?.id
        let tonight: [SongID: Int] = (try? await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT songId, COUNT(*) n FROM play WHERE sessionId = ? GROUP BY songId", arguments: [sid])
                .reduce(into: [SongID: Int]()) { $0[$1["songId"]] = $1["n"] }
        }) ?? [:]
        let favorites: [SongID: Set<SingerID>] = (try? await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT songId, singerId FROM rating WHERE favorite = 1")
                .reduce(into: [SongID: Set<SingerID>]()) { $0[$1["songId"], default: []].insert($1["singerId"]) }
        }) ?? [:]
        var pool: [QuizCandidate] = []
        for s in songs where s.readiness == .ready && (s.lyricsKind ?? .plain) >= .word && !familyHidden(s) {
            guard let r = try? await library.song(s.id), FileManager.default.fileExists(atPath: paths.instrumental(r.audioHash).path),
                  let l = lyricsService.cached(r)?.shifted(by: Double(r.lyricOffsetMs) / 1000) else { continue }
            let lang = s.language ?? l.language ?? SpeechAligner.language(for: l, hint: nil)
            pool.append(QuizCandidate(song: s, lyrics: l, ready: true, language: lang, lastQuizAt: lastQuiz[s.id], sungTonight: tonight[s.id] ?? 0, favoriteOf: favorites[s.id] ?? []))
        }
        quizPool = pool
    }

    // MARK: Saving

    func loadQuizMemory() async {
        if let rec = try? await database.writer.read({ try SettingRecord.fetchOne($0, key: "quizChampion") }) {
            quizChampion = try? JSONDecoder().decode(QuizChampion.self, from: Data(rec.json.utf8))
        }
        if let rec = try? await database.writer.read({ try SettingRecord.fetchOne($0, key: "quizBanks") }) {
            quizBanks = (try? JSONDecoder().decode([String: Int].self, from: Data(rec.json.utf8))) ?? [:]
        }
        let snap = try? await database.writer.read { db -> (Int64, String)? in
            guard let row = try Row.fetchOne(db, sql: "SELECT id, snapshot FROM quizGame WHERE endedAt IS NULL AND snapshot IS NOT NULL ORDER BY id DESC LIMIT 1") else { return nil }
            return (row["id"], row["snapshot"])
        }
        if let snap {
            if let e = try? JSONDecoder().decode(QuizEngine.self, from: Data(snap.1.utf8)) {
                quizSuspended = e
                quizGameRow = snap.0
            } else {
                // A game saved by an older version with other rules: closed rather than resumed.
                _ = try? await database.writer.write { db in try db.execute(sql: "UPDATE quizGame SET snapshot = NULL, endedAt = ? WHERE id = ?", arguments: [Date.now, snap.0]) }
            }
        }
    }

    func insertQuizGame(_ e: QuizEngine) async -> Int64? {
        guard settings.privacy.keepHistory else { return nil }
        let players = String(decoding: (try? JSONEncoder().encode(e.state.players)) ?? Data("[]".utf8), as: UTF8.self)
        return try? await database.writer.write { db in
            try db.execute(sql: "INSERT INTO quizGame (uid, format, players, startedAt) VALUES (?, ?, ?, ?)",
                           arguments: [e.state.gameID, e.state.format.rawValue, players, e.startedAt])
            return db.lastInsertedRowID
        }
    }

    func quizGameRowID(_ uid: String) async -> Int64? {
        try? await database.writer.read { db in try Int64.fetchOne(db, sql: "SELECT id FROM quizGame WHERE uid = ?", arguments: [uid]) }
    }

    func saveQuizRounds(_ logs: [QuizRoundLog], _ e: QuizEngine) {
        guard let game = quizGameRow, !logs.isEmpty, settings.privacy.keepHistory else { return }
        let enc = JSONEncoder()
        func json<T: Encodable>(_ v: T) -> String { String(decoding: (try? enc.encode(v)) ?? Data("[]".utf8), as: UTF8.self) }
        let rows = logs.map { l -> [any DatabaseValueConvertible & Sendable] in
            let p = e.state.player(l.playerID)
            let song: Int64? = l.songID
            return [game, l.playerID, p?.name ?? "?", json(p?.singerIDs ?? []), song as Int64?, l.level as Int?, l.theme as String?,
                    json(l.expected), json(l.answered), json(l.verdicts), json(l.jokers.map(\.rawValue)), l.secondsToLock as Double?, l.right, l.points, Date.now]
        }
        Task {
            try? await database.writer.write { db in
                for r in rows {
                    try db.execute(sql: """
                        INSERT INTO quizRound (quizGameId, playerId, playerName, singerIds, songId, level, theme, expected, answered, verdicts, jokers, secondsToLock, right, points, at)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, arguments: StatementArguments(r.map { $0 as DatabaseValueConvertible? }))
                }
            }
        }
    }

    func finishQuizGame(_ e: QuizEngine) {
        if let c = e.state.champion, c != quizChampion, (e.format == .match && e.state.stage != .themes) || e.format == .duel {
            quizChampion = c
            if let d = try? JSONEncoder().encode(c) {
                let json = String(decoding: d, as: UTF8.self)
                Task { try? await database.writer.write { db in try SettingRecord(key: "quizChampion", json: json).save(db) } }
            }
        }
        // Each player's cagnotte grows with the finales they win, kept from game to game.
        if e.format == .match, let banks = e.state.banks {
            for p in e.state.players { quizBanks[QuizChampion.key(p)] = banks[p.id] ?? quizBanks[QuizChampion.key(p)] ?? 0 }
            if let d = try? JSONEncoder().encode(quizBanks) {
                let json = String(decoding: d, as: UTF8.self)
                Task { try? await database.writer.write { db in try SettingRecord(key: "quizBanks", json: json).save(db) } }
            }
        }
        guard let row = quizGameRow else { return }
        let scores = String(decoding: (try? JSONEncoder().encode(e.state.scores)) ?? Data("{}".utf8), as: UTF8.self)
        let winner = e.state.winnerIDs?.compactMap { e.state.player($0)?.name }.joined(separator: " & ")
        let finale: String? = e.state.stage == .finale ? ((e.state.finaleSecured ?? 0) > 0 ? "won" : "lost") : e.state.inFinale ? (e.state.title == "Légende" ? "won" : "lost") : (e.state.finaleOffered ? "banked" : nil)
        let logs = e.pendingLogs
        if !logs.isEmpty { saveQuizRounds(logs, e) }
        quizGameRow = nil
        Task {
            try? await database.writer.write { db in
                try db.execute(sql: "UPDATE quizGame SET scores = ?, winner = ?, finale = ?, endedAt = ?, snapshot = NULL WHERE id = ?",
                               arguments: [scores, winner, finale, Date.now, row])
            }
        }
    }

    func saveQuizSnapshot(_ e: QuizEngine) {
        guard let d = try? JSONEncoder().encode(e) else { return }
        let json = String(decoding: d, as: UTF8.self), uid = e.state.gameID
        Task { try? await database.writer.write { db in try db.execute(sql: "UPDATE quizGame SET snapshot = ? WHERE uid = ?", arguments: [json, uid]) } }
    }

    func clearQuizSnapshot(_ e: QuizEngine) {
        let uid = e.state.gameID
        Task { try? await database.writer.write { db in try db.execute(sql: "UPDATE quizGame SET snapshot = NULL WHERE uid = ?", arguments: [uid]) } }
    }

    /// A suspended game replaced by a new one is closed as it stood.
    func quizAbandon(_ e: QuizEngine) {
        let uid = e.state.gameID
        let scores = String(decoding: (try? JSONEncoder().encode(e.state.scores)) ?? Data("{}".utf8), as: UTF8.self)
        Task { try? await database.writer.write { db in
            try db.execute(sql: "UPDATE quizGame SET scores = ?, endedAt = ?, snapshot = NULL WHERE uid = ?", arguments: [scores, Date.now, uid])
        } }
        quizGameRow = nil
    }

    // MARK: Stats

    public func quizStats() async -> QuizStats {
        let champion = quizChampion
        let banks = quizBanks
        // The cagnotte keys name players by their singers; show the names they last played under.
        var names: [String: String] = [:]
        for g in (try? await database.writer.read { db in try String.fetchAll(db, sql: "SELECT players FROM quizGame ORDER BY id") }) ?? [] {
            for p in (try? JSONDecoder().decode([QuizPlayer].self, from: Data(g.utf8))) ?? [] { names[QuizChampion.key(p)] = p.name }
        }
        let playerNames = names
        return (try? await database.writer.read { db -> QuizStats in
            var s = QuizStats()
            s.games = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM quizGame WHERE endedAt IS NOT NULL") ?? 0
            s.rounds = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM quizRound") ?? 0
            let right = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM quizRound WHERE right = 1") ?? 0
            s.roundAccuracy = s.rounds > 0 ? Double(right) / Double(s.rounds) : 0
            var words = 0, wordsRight = 0
            for v in try String.fetchAll(db, sql: "SELECT verdicts FROM quizRound") {
                let list = (try? JSONDecoder().decode([Bool].self, from: Data(v.utf8))) ?? []
                words += list.count
                wordsRight += list.filter { $0 }.count
            }
            s.wordAccuracy = words > 0 ? Double(wordsRight) / Double(words) : 0
            for row in try Row.fetchAll(db, sql: "SELECT players, scores FROM quizGame WHERE endedAt IS NOT NULL") {
                let players = (try? JSONDecoder().decode([QuizPlayer].self, from: Data((row["players"] as String? ?? "[]").utf8))) ?? []
                let scores = (try? JSONDecoder().decode([String: Int].self, from: Data((row["scores"] as String? ?? "{}").utf8))) ?? [:]
                for (id, v) in scores where v > s.bestScore {
                    s.bestScore = v
                    s.bestScorer = players.first { $0.id == id }?.name
                }
            }
            s.favouriteThemes = try Row.fetchAll(db, sql: "SELECT theme, COUNT(*) n FROM quizRound WHERE theme IS NOT NULL GROUP BY theme ORDER BY n DESC LIMIT 5")
                .map { RankedName(name: $0["theme"], count: $0["n"]) }
            s.topPlayers = try Row.fetchAll(db, sql: "SELECT playerName, SUM(right) n FROM quizRound GROUP BY playerName ORDER BY n DESC LIMIT 5")
                .map { RankedName(name: $0["playerName"], count: $0["n"] ?? 0) }
            for j in try String.fetchAll(db, sql: "SELECT jokers FROM quizRound") {
                s.jokersUsed += ((try? JSONDecoder().decode([String].self, from: Data(j.utf8))) ?? []).count
            }
            s.averageSecondsToLock = try Double.fetchOne(db, sql: "SELECT AVG(secondsToLock) FROM quizRound WHERE secondsToLock IS NOT NULL")
            s.longestStreak = champion?.bestStreak ?? 0
            s.streakHolder = champion?.name
            s.holderName = champion?.name
            s.holderWins = champion?.streak
            s.holderSingerIDs = champion?.singerIDs
            s.holderCagnotte = champion.map { c in banks[QuizChampion.key(QuizPlayer(id: c.playerID, name: c.name, colorHex: "", singerIDs: c.singerIDs))] ?? c.cagnotte ?? 0 }
            s.cagnottes = banks.filter { $0.value > 0 }.sorted { $0.value > $1.value }.prefix(8).map { k, v in
                RankedName(name: playerNames[k] ?? String(k.split(separator: ":").last ?? ""), count: v)
            }
            s.recent = try Row.fetchAll(db, sql: """
                SELECT g.id, g.format, g.startedAt, g.players, g.scores, g.winner,
                       (SELECT COUNT(*) FROM quizRound r WHERE r.quizGameId = g.id) rounds,
                       (SELECT COUNT(*) FROM quizRound r WHERE r.quizGameId = g.id AND r.right = 1) rightRounds
                FROM quizGame g WHERE g.endedAt IS NOT NULL ORDER BY g.id DESC LIMIT 10
                """).map { row in
                let players = (try? JSONDecoder().decode([QuizPlayer].self, from: Data((row["players"] as String? ?? "[]").utf8))) ?? []
                let scores = (try? JSONDecoder().decode([String: Int].self, from: Data((row["scores"] as String? ?? "{}").utf8))) ?? [:]
                return QuizGameSummary(id: row["id"], format: QuizFormat(rawValue: row["format"]) ?? .match, startedAt: row["startedAt"],
                                       players: players.map { RankedName(name: $0.name, count: scores[$0.id] ?? 0, colorHex: $0.colorHex) },
                                       winner: row["winner"], rounds: row["rounds"], rightRounds: row["rightRounds"])
            }
            return s
        }) ?? QuizStats()
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
#endif
