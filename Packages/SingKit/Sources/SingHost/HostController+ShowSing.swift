#if os(macOS)
import Foundation
import SingCore

/// Live points of everyone singing the same song, for a show battle or one queued in the karaoke.
struct LiveBattle {
    var players: [ShowPlayer]
    var teams: [ShowTeam]
    /// Mic of each player who takes part.
    var sources: [String: String]
    var voices: [String: String]
    var meters: [String: BattleMeter]
    var tolerance: Float
    var sentAt = Date.distantPast

    var points: [String: Int] { meters.mapValues(\.points) }
    var scores: ShowScores {
        let on = players.filter { meters[$0.id] != nil }
        return ShowScores(ranking: ShowTeams.ranking(on, points: points), teamRanking: ShowTeams.teamRanking(teams, players: on, points: points, counting: Set(meters.keys)))
    }
}

/// The singing games: relay, battle and solo, and which mic is heard when.
extension HostController {
    // MARK: Mics

    /// Player to mic: the one chosen, their device, else the Mac's mic, shared by all those left.
    func showMics(_ players: [ShowPlayer]) -> [String: String] {
        let phones = Set(mic.phones.devices.map(\.padID))
        let macOn = mic.isRunning && mic.usesMacMic
        var out: [String: String] = [:]
        for p in players {
            if let s = p.micSourceID, s.hasPrefix("input-") ? macOn && (Int(s.dropFirst(6)) ?? 99) < max(1, mic.channelCount) : phones.contains(String(s.dropFirst(6))) {
                out[p.id] = s
            } else if let pad = p.padID, phones.contains(pad) {
                out[p.id] = "phone-\(pad)"
            } else if let s = p.singerID, let d = mic.phones.devices.first(where: { $0.singerID == s }) {
                out[p.id] = "phone-\(d.padID)"
            }
        }
        if macOn, !out.values.contains(where: { $0.hasPrefix("input-") }) { for p in players where out[p.id] == nil { out[p.id] = "mac" } }
        return out
    }

    /// Asked each time a mic comes or goes. A battle keeps the mics it started with.
    func refreshShowMics() {
        guard var g = show else { return }
        showSources = showMics(g.state.players)
        g.state.micless = g.state.players.map(\.id).filter { showSources[$0] == nil || (showSources[$0] == "mac" && showSources.values.count { $0 == "mac" } > 1) }
        g.state.sharedMic = !showSources.isEmpty && Set(showSources.values).count < showSources.count
        if g.state != show?.state { show = g; scheduleBroadcast() }
    }

    /// Players on different inputs of one interface can only be opened one by one when they are mixed apart.
    var showSplitsInputs: Bool { micGate != nil && Set(showSources.values.filter { $0.hasPrefix("input-") }).count > 1 }

    func gateLets(_ id: String, _ gate: Set<String>) -> Bool {
        gate.contains(id) || (id.hasPrefix("input-") && (gate.contains("mac") || (!showSplitsInputs && gate.contains { $0.hasPrefix("input-") })))
    }

    /// The pitch heard by one of the show's mics.
    func showPitch(_ source: String) -> (midi: Float?, level: Float) {
        if source.hasPrefix("phone-") {
            guard let d = mic.phones.device(String(source.dropFirst(6))), Date.now.timeIntervalSince(d.lastPacket) < 1 else { return (nil, 0) }
            return (d.pitch.midi, d.meter.value)
        }
        if source.hasPrefix("input-"), mic.channelCount > 1, let c = Int(source.dropFirst(6)), mic.channelPitch.indices.contains(c) {
            return (mic.channelPitch[c].midi, mic.channelLevels[safe: c] ?? 0)
        }
        return (mic.livePitch.midi, mic.level)
    }

    /// The voice drawn on the guide while mics are gated: the loudest one open.
    var showMidi: Float? { (micGate ?? []).map(showPitch).max { $0.level < $1.level }?.midi }

    /// Thirty times a second while a song plays: every show mic is followed, open or not.
    func sampleShow(at t: Double, shift: Float) {
        if showSinging {
            for s in Set(showSources.values) {
                let p = showPitch(s)
                showKeepers[s, default: ScoreKeeper()].add(time: t, sungMidi: p.midi.map { $0 - shift }, level: p.level, shift: shift)
            }
        }
        guard var b = liveBattle else { return }
        for (id, s) in b.sources { b.meters[id]?.add(time: t, sung: showPitch(s).midi.map { $0 - shift }, track: pitchTrack, lyrics: lyrics, tolerance: b.tolerance) }
        let send = Date.now.timeIntervalSince(b.sentAt) > 0.25
        if send { b.sentAt = .now }
        liveBattle = b
        if send { Task { await server?.broadcast(.showScores(b.scores)) } }
    }

    /// The ranking as it stands, for the TV, which asks for it at its own pace.
    public var battleScores: ShowScores? { liveBattle?.scores }

    // MARK: Songs

    /// Ready songs with synced lyrics, neither too short nor endless.
    func showSongs() -> [SongSummary] {
        songs.filter { $0.readiness == .ready && ($0.lyricsKind ?? .plain) >= .line && (90_000...360_000).contains($0.durationMs) && !familyHidden($0) }
    }

    /// The song asked for, else one the room knows, not sung yet in this game.
    func showPickSong(for player: ShowPlayer? = nil) -> SongSummary? {
        guard var g = show else { return nil }
        if let id = showSameSong ?? (g.setup.kind == .evening ? nil : g.setup.songID), let s = songs.first(where: { $0.id == id }) { showSameSong = nil; return s }
        let all = showSongs()
        let used = Set(g.sungSongs)
        let fresh = all.filter { !used.contains($0.id) }
        let pool = (fresh.isEmpty ? all : fresh).sorted { $0.id < $1.id }
        guard !pool.isEmpty else { return nil }
        let weights = pool.map { Double(min($0.playCount, 20)) + 2 }
        var r = g.rng.unit() * weights.reduce(0, +)
        show?.rng = g.rng
        for (s, w) in zip(pool, weights) { r -= w; if r <= 0 { return s } }
        return pool.last
    }

    /// Loads a song on the ordinary stage, so its lyrics, melody and position reach every screen as usual.
    func showLoad(_ song: SongSummary, players: [ShowPlayer]) async -> Bool {
        playGeneration += 1
        let generation = playGeneration
        guard let record = try? await library.song(song.id), separation.isReady(record) else { return false }
        let found = await lyricsService.resolve(record)?.shifted(by: Double(record.lyricOffsetMs) / 1000).romanized()
        guard let found, found.kind >= .line, generation == playGeneration, !Task.isCancelled else { return false }
        do { try playback.load(instrumental: paths.instrumental(record.audioHash), vocals: paths.vocals(record.audioHash)) } catch {
            logError("show load: \(error.localizedDescription)")
            return false
        }
        let people = players.enumerated().map { i, p in singers.first { $0.id == p.singerID } ?? Singer(id: -Int64(i + 1), name: p.name, emoji: p.emoji, colorHex: p.colorHex) }
        nowPlaying = NowPlaying(entry: QueueEntry(song: summary(record), singers: people, addedBy: "show"), state: .preparing, guideVocal: settings.playback.defaultGuideVocal)
        nowPlaying.lyricOffsetMs = record.lyricOffsetMs
        lyrics = found
        let melody = await loadPitch(record, lyrics: found)
        let gain = settings.playback.normalizeLoudness ? await loudnessGain(record, stems: true) : 1
        guard generation == playGeneration, !Task.isCancelled else { return false }
        setPitchTrack(melody)
        playback.normalization = gain
        playback.guideVocal = record.defaultGuideVocal ?? settings.playback.defaultGuideVocal
        nowPlaying.guideVocal = playback.guideVocal
        let prefs = songPrefs[song.id] ?? SongPrefs()
        playback.keyShift = prefs.keyShift
        playback.tempo = prefs.tempo
        nowPlaying.keyShift = prefs.keyShift
        nowPlaying.tempo = prefs.tempo
        show?.sungSongs.append(song.id)
        show?.state.song = QuizSong(id: song.id, title: song.title, artist: song.artist, year: song.year, hasArtwork: song.hasArtwork, palette: song.palette)
        return true
    }

    func showPlaySong() -> Bool {
        guard let entry = nowPlaying.entry else { return false }
        resetLiveScore()
        showKeepers = [:]
        showSongOver = false
        showSinging = true
        usedLoop = false
        do { try playback.play(from: 0) } catch {
            showSinging = false
            lastError = "Audio output error: \(error.localizedDescription)"
            return false
        }
        nowPlaying.state = .playing
        nowPlaying.positionMs = 0
        nowPlaying.positionAt = .now
        if session == nil { Task { await startSession() } }
        beginPlay(entry)
        startTake(entry)
        startMeters()
        scheduleBroadcast()
        return true
    }

    /// Fades the song out when it is cut short, then gives the stage and every mic back.
    func showEndSong(score: Int?, own: [SingerID: Int] = [:]) async {
        let cut = playback.isPlaying
        // The voices still open are heard to their last note: gates close with the music.
        if cut { await playback.fadeOutAndStop(1.2) }
        finishTake(playID: currentPlay?.id, score: score)
        finishCurrentPlay(skipped: cut && score == nil, score: score.map(Double.init), own: own)
        showStopSong()
    }

    /// At once, for a change of mode: nothing of the show stays on stage nor on the mics.
    func showStopSong() {
        let used = showSinging || nowPlaying.entry?.addedBy == "show"
        showSinging = false
        showSongOver = false
        openMics(nil)
        guard used else { return }
        liveBattle = nil
        playGeneration += 1
        pitchTask?.cancel()
        discardTake()
        finishCurrentPlay(skipped: true)
        playback.stop()
        lyrics = nil
        setPitchTrack(nil)
        nowPlaying = NowPlaying(state: .idle, guideVocal: settings.playback.defaultGuideVocal)
    }

    /// Which mics are heard; nil gives them all back their own volume.
    func openMics(_ gate: Set<String>?) {
        let split = showSplitsInputs
        micGate = gate
        if split != showSplitsInputs { mic.separateMics = settings.playback.separateMics || showSplitsInputs; applySourceGains() }
    }

    // MARK: Segments

    func showSingSegment(_ s: ShowSegment) async -> Bool {
        guard let g = show else { return false }
        var players = g.state.players
        if s.kind == .solo {
            guard let p = show?.soloist(team: s.teamID, able: Set(showSources.keys)) else { return false }
            players = [p]
            show?.state.singers = [p.id]
        }
        var loaded = false
        for _ in 0..<6 where !loaded {
            guard let song = showPickSong(for: s.kind == .solo ? players.first : nil) else { break }
            loaded = await showLoad(song, players: Array(players.prefix(8)))
            if !loaded { show?.sungSongs.append(song.id) }
            guard !Task.isCancelled else { return false }
        }
        guard loaded else {
            showToast("Aucune chanson prête avec des paroles synchronisées.")
            showStopSong()
            return false
        }
        if s.kind == .relay, !showPrepareRelay() { showStopSong(); return false }
        if s.kind == .battle { show?.state.battle = ShowBattleState(voices: BattleParts.assign(players, teams: g.state.teams, lyrics: lyrics)) }
        openMics([])
        guard await showTitle() else { return false }
        refreshShowMics()
        if s.kind == .battle {
            guard showPrepareBattle() else {
                showToast("La Battle demande au moins deux micros, un par chanteur, dans deux équipes différentes.")
                showStopSong()
                return false
            }
        } else if s.kind == .solo {
            openMics(showSources[players[0].id].map { [$0] } ?? nil)
        } else {
            showRelayStep(at: -.infinity)
        }
        showPhase(.countdown, seconds: 3)
        showSound("quiz-lock")
        guard await showWait(3), show != nil else { return false }
        guard showPlaySong() else { showStopSong(); return false }
        showPhase(.singing)
        switch s.kind {
        case .relay: await showRelayLoop()
        default:
            while !Task.isCancelled, !showSongOver { try? await Task.sleep(for: .milliseconds(100)) }
        }
        guard !Task.isCancelled else { return false }
        switch s.kind {
        case .relay: await showCloseRelay()
        case .battle: await showCloseBattle()
        default: await showCloseSolo(players[0])
        }
        guard !Task.isCancelled else { return false }
        return await showResults()
    }

    // MARK: Relay

    func showPrepareRelay() -> Bool {
        guard var g = show, let l = lyrics else { return false }
        let ids = g.state.players.map(\.id)
        let seed = g.rng.next()
        var elimination = g.settings.relayElimination && g.setup.kind == .relay
        var engine = RelayEngine(lyrics: l, players: ids, settings: g.settings, elimination: elimination, seed: seed)
        if engine == nil, elimination {
            elimination = false
            showToast("Cette chanson est trop courte pour une élimination à \(ids.count) : relais classique.")
            engine = RelayEngine(lyrics: l, players: ids, settings: g.settings, elimination: false, seed: seed)
        }
        guard let engine else { return false }
        g.relay = engine
        show = g
        return true
    }

    func showRelayLoop() async {
        while !Task.isCancelled, !showSongOver, show?.relay != nil {
            if show?.state.paused != true, showRelayStep(at: lyricTime) { scheduleBroadcast() }
            if show?.relay?.over == true { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    /// One look at the clock: announce, hand over the mics, judge. Returns true when screens must hear about it.
    @discardableResult
    func showRelayStep(at t: Double) -> Bool {
        guard var g = show, var r = g.relay else { return false }
        var changed = false
        let able = Set(showSources.filter { s in
            // A phone that stopped sending is not drawn; a shared mic always is.
            !s.value.hasPrefix("phone-") || mic.phones.activeDevices.contains { "phone-\($0.padID)" == s.value }
        }.keys)
        let gate = Double(g.settings.relayGateMs) / 1000
        if let c = r.current, c.kind == "solo", Double(c.startMs) / 1000 > t + 0.8, !able.isEmpty, !able.contains(c.playerIDs[0]), t > -.infinity {
            if r.redraw(available: able) != nil { changed = true }
        }
        // The end of a stage is judged before anyone is drawn for the next.
        let margin = gate + micLag + 0.05
        for turn in r.turns.suffix(3) where t >= Double(turn.endMs) / 1000 + (turn.kind == "all" ? 0 : margin) && !g.judged.contains(turn.index) {
            g.judged.insert(turn.index)
            guard turn.kind != "all" else { continue }
            let from = Double(turn.startMs) / 1000 - 0.1, to = Double(turn.endMs) / 1000 + 0.1
            var measures: [String: TurnMeasure] = [:]
            for id in turn.playerIDs {
                guard let s = showSources[id], let k = showKeepers[s] else { continue }
                measures[id] = k.measure(track: pitchTrack, from: from, to: to, tolerance: g.settings.tolerance)
            }
            // Nobody can be judged without a mic: the turn does not count, for good or ill.
            if measures.isEmpty { r.void(turn.index) } else {
                let gone = r.judge(turn.index, measures)
                if let last = r.results.last, turn.kind == "solo" { showSound(last.passed ? "quiz-word-right" : "quiz-word-wrong") }
                if let id = gone.first, let p = g.state.player(id) { g.state.event = QuizEvent(kind: "out", playerID: id, text: "\(p.name) quitte la chaîne") }
            }
            changed = true
        }
        if t < .infinity, let at = r.announceAt, t >= at, r.draw(available: able) != nil {
            changed = true
            if t > -.infinity { showSound("quiz-lock") }
        }
        g.relay = r
        // Written only when something happened: every screen watching the show would redraw 40 times a second.
        if changed { show = g }
        // From a little before the line to a little after it.
        let open = r.turns.suffix(3).filter { t >= Double($0.startMs) / 1000 - gate && t <= Double($0.endMs) / 1000 + gate }
        openMics(Set(open.flatMap(\.playerIDs).compactMap { showSources[$0] }))
        return changed || r.turns.contains { abs(Double($0.startMs) / 1000 - t) < 0.03 }
    }

    func showCloseRelay() async {
        // The last lines, sung but not judged yet when the song stops by itself.
        showRelayStep(at: playback.isPlaying ? lyricTime : .infinity)
        guard let r = show?.relay else { return }
        let sung = Set(r.results.map(\.playerID))
        show?.setPoints(r.average, played: sung)
        for (id, v) in r.singing { show?.evening?.heard(id, accuracy: v.sum / Double(max(1, v.count)), weight: v.count) }
        show?.evening?.heardChain(r.bestChain)
        show?.state.relay = r.state(at: .infinity)
        await showEndSong(score: r.results.isEmpty ? nil : r.results.map(\.accuracy).reduce(0, +) / r.results.count)
    }

    // MARK: Battle

    func showPrepareBattle() -> Bool {
        guard let g = show, g.battleReady(sources: showSources) else { return false }
        let ids = ShowGame.singers(g.state.players, sources: showSources)
        let on = g.state.players.filter { ids.contains($0.id) }
        startBattle(on, teams: g.state.teams, sources: showSources.filter { ids.contains($0.key) }, tolerance: g.settings.tolerance)
        show?.state.battle = ShowBattleState(voices: liveBattle?.voices ?? [:], silent: g.state.players.map(\.id).filter { !ids.contains($0) })
        openMics(Set(showSources.filter { ids.contains($0.key) }.values))
        return true
    }

    func startBattle(_ players: [ShowPlayer], teams: [ShowTeam], sources: [String: String], tolerance: Float) {
        let voices = BattleParts.assign(players, teams: teams, lyrics: lyrics)
        liveBattle = LiveBattle(players: players, teams: teams, sources: sources, voices: voices,
                                meters: Dictionary(uniqueKeysWithValues: players.map { ($0.id, BattleMeter(track: pitchTrack, lyrics: lyrics, voice: voices[$0.id])) }), tolerance: tolerance)
    }

    func showCloseBattle() async {
        guard let b = liveBattle else { return }
        show?.setPoints(b.points, played: Set(b.meters.keys))
        for (id, m) in b.meters { show?.evening?.heard(id, accuracy: Double(m.accuracy)) }
        var own: [SingerID: Int] = [:]
        for p in b.players { if let s = p.singerID { own[s] = (b.points[p.id] ?? 0) / 100 } }
        await showEndSong(score: b.points.isEmpty ? nil : b.points.values.reduce(0, +) / b.points.count / 100, own: own)
    }

    // MARK: Solo

    func showCloseSolo(_ p: ShowPlayer) async {
        let score = showSources[p.id].flatMap { showKeepers[$0] }?.result(track: pitchTrack, upTo: playback.duration, tolerance: show?.settings.tolerance ?? 1)?.total
        show?.setPoints([p.id: score ?? 0], played: [p.id])
        show?.evening?.heard(p.id, accuracy: Double(score ?? 0), weight: score == nil ? 0 : 1)
        await showEndSong(score: score, own: p.singerID.flatMap { s in score.map { [s: $0] } } ?? [:])
    }

    // MARK: Queued battle

    /// "Everyone together" on a karaoke song: each singer on their own mic, points live.
    func startQueuedBattle(_ entry: QueueEntry) {
        liveBattle = nil
        guard entry.liveBattle == true, entry.singers.count >= 2 else { return }
        var sources: [SingerID: String] = [:]
        for d in mic.phones.devices { if let s = d.singerID { sources[s] = "phone-\(d.padID)" } }
        let left = entry.singers.filter { sources[$0.id] == nil }
        if mic.isRunning, mic.usesMacMic {
            if mic.channelCount > 1 {
                for (i, s) in entry.singers.prefix(4).enumerated() where sources[s.id] == nil {
                    let ch = settings.playback.micSlots[safe: i] ?? i
                    if ch < mic.channelCount { sources[s.id] = "input-\(ch)" }
                }
            } else if let s = left.first { sources[s.id] = "mac" }
        }
        let players = entry.singers.filter { sources[$0.id] != nil }.map { ShowPlayer(id: "\($0.id)", name: $0.name, emoji: $0.emoji, colorHex: $0.colorHex, singerID: $0.id) }
        guard players.count >= 2 else {
            showToast("La Battle demande au moins deux micros, un par chanteur, dans deux équipes différentes.")
            return
        }
        startBattle(players, teams: [], sources: Dictionary(uniqueKeysWithValues: players.map { ($0.id, sources[$0.singerID!]!) }), tolerance: scoreTolerance)
    }

    /// The results show the same points as the live ranking, out of 100.
    func applyQueuedBattle() {
        guard let b = liveBattle, var r = lastResult else { return }
        liveBattle = nil
        let ranked = b.scores.ranking
        func score(_ n: Int) -> Int { Int((Double(n) / 100).rounded()) }
        r.perSinger = ranked.map { RankedName(name: $0.name, count: score($0.points), colorHex: $0.colorHex) }
        r.details = r.details?.compactMap { d in
            guard let p = b.players.first(where: { $0.singerID == d.singerID }) else { return nil }
            var d = d
            d.total = score(b.points[p.id] ?? 0)
            d.grade = ScoreKeeper.grade(d.total)
            return d
        }
        let total = ranked.isEmpty ? nil : score(ranked.map(\.points).reduce(0, +) / ranked.count)
        r.total = total
        r.grade = total.map(ScoreKeeper.grade)
        if let win = ranked.first { r.title = ranked.count { $0.place == 1 } > 1 ? "It's a tie!" : "\(win.name) wins the battle!" }
        lastResult = r
    }
}
#endif
