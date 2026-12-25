#if os(macOS)
import Foundation
import SingCore

/// The blind test: which stems are heard when, answers and buzzers, and the next line sung to double.
extension HostController {
    // MARK: Library

    func showBlindPool() async -> [BlindCandidate] {
        var out: [BlindCandidate] = []
        for s in songs where s.readiness == .ready && !familyHidden(s) {
            guard let r = try? await library.song(s.id), separation.isReady(r) else { continue }
            let l = lyricsService.cached(r)?.shifted(by: Double(r.lyricOffsetMs) / 1000)
            out.append(BlindCandidate(song: s, lyrics: l, language: s.language ?? l?.language, separated: true, layersStart: paths.gameStems(r.audioHash)?.start))
        }
        return out
    }

    var deck: StemDeck {
        if let d = showDeck { return d }
        let d = StemDeck(engine: playback.engineForCue)
        showDeck = d
        return d
    }

    // MARK: Flow

    func showBlindSegment() async -> Bool {
        guard var g = show else { return false }
        let evening = g.setup.kind == .evening
        let pool = await showBlindPool()
        let questions = BlindPlanner.plan(pool, settings: g.settings, count: evening ? g.settings.eveningQuestions : g.settings.blindQuestions, used: showNight.current(), rng: &g.rng)
        guard !questions.isEmpty, !Task.isCancelled else {
            showToast("Pas assez de chansons prêtes pour ce blind test : il en faut au moins quatre, pas encore entendues ce soir.")
            return false
        }
        show?.rng = g.rng
        show?.blind = BlindEngine(questions: questions, players: g.state.players.map(\.id), settings: g.settings)
        guard await showTitle(), await showBlindQuestions() else { return false }
        return await showResults()
    }

    /// Every question left, from the one the game is at.
    func showBlindQuestions() async -> Bool {
        while !Task.isCancelled, let b = show?.blind, let q = b.question {
            showNight.add(q.song.id)
            saveShowNight()
            let played = await showBlindQuestion(q)
            guard !Task.isCancelled, show != nil else { return false }
            if !played {
                show?.blind?.dropQuestion()
                if show?.blind?.question == nil { break }
                continue
            }
            if show?.blind?.next() != true { break }
            if show?.setup.kind == .blind, let g = show { saveShow(g) }
        }
        guard !Task.isCancelled, let g = show, let b = g.blind else { return false }
        show?.setPoints(b.scores, played: Set(b.players))
        if let f = b.fastest { show?.evening?.heardFastest(f.player, seconds: f.seconds) }
        return true
    }

    func showBlindFiles(_ q: BlindQuestion, _ hash: String) -> [URL] {
        if q.kind == .layers, let s = paths.gameStems(hash) { return s.files + [paths.vocals(hash)] }
        return [paths.instrumental(hash), paths.vocals(hash)]
    }

    func showBlindQuestion(_ q: BlindQuestion) async -> Bool {
        guard let g = show, let record = try? await library.song(q.song.id) else { return false }
        let rules = g.settings
        let gain = settings.playback.normalizeLoudness ? await loudnessGain(record, stems: true) : 1
        do {
            try deck.load(showBlindFiles(q, record.audioHash), semitones: q.kind == .helium ? rules.heliumSemitones : nil)
        } catch {
            logError("blind test: \(error.localizedDescription)")
            return false
        }
        deck.volume = settings.playback.musicVolume * gain
        var from = q.from, until = q.until
        switch q.kind {
        case .layers:
            for i in 1..<4 { deck.setVolume(i, 0) }
        case .riff:
            deck.setVolume(1, 0)
            // Among the moments nobody sings, the liveliest one near the one drawn.
            if let l = lyricsService.cached(record)?.shifted(by: Double(record.lyricOffsetMs) / 1000) {
                let spots = BlindPlanner.riffs(l, duration: Double(record.durationMs) / 1000, seconds: rules.riffSeconds)
                let url = paths.instrumental(record.audioHash), length = rules.riffSeconds
                if let best = await Task.detached(priority: .userInitiated, operation: { Envelope.loudest(url, starts: spots, seconds: length) }).value {
                    (from, until) = (best, best + length)
                }
            }
        case .helium:
            deck.setVolume(0, rules.heliumBacking)
        case .intro, .missingWords:
            break
        }
        guard !Task.isCancelled else { return false }
        if rules.singToDouble, !showSources.isEmpty { showPrepareRecognizer(record) }
        // "Écoutez…" before the first note, so nobody is caught talking.
        if show?.blind?.index == 0 { playback.stopQuizLoop(fade: 0.4) }
        let limit = q.kind == .layers ? rules.layerSeconds * 4 + 3 : max(rules.answerSeconds, until - from + 3)
        showElapsed = 0
        showOpenedAt = .now
        show?.state.blind = nil
        showPhase(.question, seconds: limit)
        do { try deck.play(from: from, until: until) } catch {
            lastError = "Audio output error: \(error.localizedDescription)"
            return false
        }
        guard await showListenForAnswers(q, from: from, until: until, limit: limit) else { return false }
        await showBlindReveal(q, record)
        return !Task.isCancelled
    }

    /// The question while it is open: layers come in, passages come back, buzzes stop the music.
    func showListenForAnswers(_ q: BlindQuestion, from: Double, until: Double, limit: Double) async -> Bool {
        let rules = show?.settings ?? settings.show
        var last = Date.now, silentSince: Date?
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
            let now = Date.now, dt = now.timeIntervalSince(last)
            last = now
            guard let g = show, let b = g.blind else { return false }
            if b.revealed { return true }
            if g.state.paused { continue }
            if g.state.phase == .buzzed {
                if let end = g.state.timerEndsAt, now >= end, let who = b.buzzed { showBuzzAnswer(who, choice: nil, right: false) }
                continue
            }
            showElapsed += dt
            let present = showPresent
            if b.mode == .choices ? b.allAnswered(present: present) : b.everyoneOut(present: present) { return true }
            if showElapsed >= limit { return true }
            if q.kind == .layers {
                let layer = min(3, Int(showElapsed / rules.layerSeconds))
                if layer > b.layer {
                    show?.blind?.setLayer(layer)
                    deck.setVolume(layer, 1, over: 0.25)
                    scheduleBroadcast()
                }
            }
            if q.kind == .missingWords, let mute = q.muteFrom, deck.isPlaying {
                let quiet = deck.position >= mute
                if quiet != showMuted { showMuted = quiet; deck.setVolume(1, quiet ? 0 : 1, over: 0.06) }
            }
            // A short passage comes back after a silence as long as the time runs.
            if q.kind != .layers, !deck.isPlaying, !deck.paused {
                if silentSince == nil { silentSince = now }
                if let s = silentSince, now.timeIntervalSince(s) > 2, limit - showElapsed > (until - from) * 0.6 {
                    silentSince = nil
                    if q.kind == .missingWords { showMuted = false; deck.setVolume(1, 1) }
                    try? deck.play(from: from, until: until)
                }
            } else { silentSince = nil }
        }
        return false
    }

    /// Players who can answer now: on a connected device, or without any (the Mac answers for them).
    var showPresent: Set<String> {
        let pads = Set(connectedPads.map(\.padID))
        return Set((show?.state.players ?? []).filter { p in p.padID.map { pads.contains($0) || $0 == "mac" } ?? pads.isEmpty }.map(\.id))
    }

    func showBlindReveal(_ q: BlindQuestion, _ record: SongRecord) async {
        deck.stop()
        showMuted = false
        show?.blind?.reveal()
        let right = show?.blind?.gained?.isEmpty == false
        showCountBlind()
        showSound(right ? "quiz-win" : "quiz-miss")
        // Asked now that it can no longer help anyone answer.
        let able = Set(showSources.keys)
        let line = showNextLine(record)
        let singer = line != nil && showRecognizer?.engine != nil ? show?.blind?.offerSong(to: able) : nil
        showPhase(.reveal)
        // The song as everyone knows it.
        let duration = Double(record.durationMs) / 1000
        if (try? deck.load([paths.instrumental(record.audioHash), paths.vocals(record.audioHash)])) != nil {
            let from = q.kind == .missingWords ? q.from : BlindPlanner.chorus(line?.lyrics, duration: duration, seconds: 8) ?? q.from
            try? deck.play(from: from, until: min(duration, from + 9))
        }
        guard await showWait(7, skippable: true) else { return }
        await deck.fadeOut(0.5)
        guard !Task.isCancelled else { return }
        if let singer, let line { await showSingNext(singer, line) }
    }

    func showCountBlind() {
        guard let b = show?.blind else { return }
        show?.setPoints(b.scores, played: Set(b.players))
    }

    // MARK: Answers

    func showAnswer(_ id: String, choice: Int) {
        guard let g = show, !g.state.paused else { return }
        if g.state.phase == .buzzed { showBuzzAnswer(id, choice: choice, right: nil); return }
        guard g.state.phase == .question, show?.blind?.answer(id, choice: choice, elapsed: showElapsed) == true else { return }
        showSound("quiz-lock")
        scheduleBroadcast()
    }

    func showBuzz(_ id: String, at: Date?) {
        guard let g = show, g.state.phase == .question, !g.state.paused else { return }
        guard show?.blind?.buzz(id, at: at, openedAt: showOpenedAt, now: .now) == true else { return }
        guard showBuzzTask == nil else { return }
        // The music stops at the first buzz; an earlier one may still be on its way.
        deck.pause()
        showSound("quiz-bell")
        let index = g.blind?.index
        showBuzzTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self else { return }
            self.showBuzzTask = nil
            guard self.show?.blind?.index == index, self.show?.state.phase == .question, self.show?.blind?.settleBuzz(elapsed: self.showElapsed) != nil else { return }
            self.showPhase(.buzzed, seconds: self.show?.settings.buzzSeconds)
        }
    }

    func showBuzzAnswer(_ id: String, choice: Int?, right: Bool?) {
        guard let g = show, let b = g.blind, !(b.aloud && right == nil), let ok = show?.blind?.answerBuzz(id, choice: choice, right: right) else { return }
        if ok { show?.blind?.reveal(); return }
        showSound("quiz-word-wrong")
        guard show?.blind?.everyoneOut(present: showPresent) == false else { showPhase(.question); return }
        // The music goes on for the others, with the time that was left.
        let limit = b.question?.kind == .layers ? g.settings.layerSeconds * 4 + 3 : g.settings.answerSeconds
        showPhase(.question, seconds: max(3, limit - showElapsed))
        deck.resume()
    }

    /// The host's word on a spoken answer; at the reveal it can still be corrected.
    func showJudge(_ right: Bool) {
        guard let g = show, let who = g.blind?.buzzed, g.state.phase == .buzzed else { return }
        showBuzzAnswer(who, choice: nil, right: right)
    }

    /// Skipped: the answer is shown, and whoever had it right keeps their points.
    func showSkipQuestion() { show?.blind?.reveal() }

    // MARK: Sing to double

    struct NextLine { var plan: QuizBlankPlan; var lyrics: Lyrics; var record: SongRecord; var before: String }

    /// A line to sing after a short run-up; nil when the song has no word-by-word lyrics.
    func showNextLine(_ record: SongRecord) -> NextLine? {
        guard let l = lyricsService.cached(record)?.shifted(by: Double(record.lyricOffsetMs) / 1000), l.kind >= .word else { return nil }
        var rng = SeededRandom(seed: UInt64(bitPattern: record.id ?? 1))
        guard let plan = QuizPlanner.blank(in: l, duration: Double(record.durationMs) / 1000, words: 3...6, leadIn: 9, preferRepeated: true, rng: &rng), plan.firstLine > 0 else { return nil }
        return NextLine(plan: plan, lyrics: l, record: record, before: l.lines[plan.firstLine - 1].text)
    }

    /// Readied while the question plays, without a word to any screen: the language would be a clue.
    func showPrepareRecognizer(_ record: SongRecord) {
        guard let l = lyricsService.cached(record) else { showRecognizer = nil; return }
        let language = QuizJudge.detectLanguage(l.lines.prefix(60).map(\.text).joined(separator: "\n"), hint: record.language ?? l.language)
        guard showRecognizer?.language != language || showRecognizer?.engine == nil else { return }
        showRecognizer = (language, nil)
        Task { [weak self] in
            let e = await QuizListener.prepare(language: language) { _ in }
            if self?.showRecognizer?.language == language { self?.showRecognizer = (language, e) }
        }
    }

    func showSingNext(_ singer: String, _ next: NextLine) async {
        guard let source = showSources[singer], let r = showRecognizer, let engine = r.engine else { return }
        showSingAnswer = nil
        showPhase(.singOffer, seconds: 7)
        guard await showWait(7, until: { [weak self] in self?.showSingAnswer != nil }) else { return }
        guard showSingAnswer == true else { show?.blind?.declineSong(); scheduleBroadcast(); return }
        let listener = QuizListener(playerID: singer, sourceID: source == "mac" ? "input-any" : source, taps: mic.phones.dry)
        showListener = listener
        var words: [String] = []
        listener.onWords = { [weak self] w in
            words = w
            self?.show?.state.blind?.words = w
            self?.scheduleBroadcast()
        }
        let vocabulary = Array(Set(next.lyrics.lines.flatMap { QuizPlanner.words(of: $0) })).sorted()
        try? await listener.warmUp(engine: engine, vocabulary: vocabulary)
        guard !Task.isCancelled, show != nil else { return }
        var screen = ShowBlindState(index: 0, total: 0, kind: .layers, mode: .choices, value: 0)
        screen.line = next.before
        show?.state.blind = screen
        showPhase(.singNext)
        try? deck.play(from: next.plan.playFrom, until: next.plan.startTime - 0.05)
        guard await showWait(next.plan.startTime - next.plan.playFrom + 0.1, until: { [weak self] in self?.deck.isPlaying == false && self?.deck.paused == false }) else { return }
        showSound("quiz-stop")
        listener.listen()
        show?.setPhase(.singNext, seconds: 9)
        scheduleBroadcast()
        let strictness = settings.quiz.strictness
        func right() -> Bool { QuizJudge.allRight(QuizJudge.judge(expected: next.plan.words, answered: words, strictness: strictness, language: r.language)) }
        guard await showWait(9, skippable: true, until: { right() }) else { return }
        showStopListening()
        let ok = right()
        show?.blind?.sang(right: ok)
        show?.state.blind?.expected = next.plan.words.joined(separator: " ")
        show?.state.timerEndsAt = nil
        showCountBlind()
        showSound(ok ? "quiz-win" : "quiz-miss")
        scheduleBroadcast()
        _ = await showWait(4, skippable: true)
    }

    func showStopListening() {
        guard let l = showListener else { return }
        l.stop()
        showListener = nil
    }
}

/// Loudness of a file over time, to choose passages worth hearing.
enum Envelope {
    static let step = 0.25

    static func of(_ s: StereoAudio) -> [Float] {
        let hop = max(1, Int(step * s.sampleRate))
        return stride(from: 0, to: s.count, by: hop).map { i in
            var sum: Float = 0, n = 0
            for k in stride(from: i, to: min(i + hop, s.count), by: 8) { let x = (s.left[k] + s.right[k]) / 2; sum += x * x; n += 1 }
            return (sum / Float(max(1, n))).squareRoot()
        }
    }

    static func loudest(_ url: URL, starts: [Double], seconds: Double) -> Double? {
        guard !starts.isEmpty, let audio = try? StereoAudio.load(url) else { return nil }
        let e = of(audio)
        func level(_ t: Double) -> Float {
            let r = Int(t / step)..<min(e.count, Int((t + seconds) / step) + 1)
            return r.isEmpty ? 0 : e[r].reduce(0, +) / Float(r.count)
        }
        return starts.max { level($0) < level($1) }
    }

    /// Where drums, bass and the rest all play, with a voice by the end: the best passage for the layers, or nil.
    static func layers(drums: [Float], bass: [Float], other: [Float], vocals: [Float], seconds: Double = 24) -> Double? {
        let n = Int(seconds / step)
        let count = min(drums.count, bass.count, other.count, vocals.count)
        guard count > n else { return nil }
        let audible: Float = 0.01
        func mean(_ x: [Float], _ r: Range<Int>) -> Float { x[r].reduce(0, +) / Float(r.count) }
        var best: (start: Int, score: Float)?
        for i in Swift.stride(from: 0, through: count - n, by: 4) {
            let all = i..<(i + n), end = (i + n * 3 / 4)..<(i + n)
            let d = mean(drums, all), b = mean(bass, all), o = mean(other, all), v = mean(vocals, end)
            // Drums are heard alone at first: they must be there from the start.
            guard mean(drums, i..<(i + n / 4)) > audible, b > audible, o > audible, v > audible else { continue }
            let score = min(d, b, o, v)
            if score > best?.score ?? 0 { best = (i, score) }
        }
        return best.map { Double($0.start) * step }
    }
}
#endif
