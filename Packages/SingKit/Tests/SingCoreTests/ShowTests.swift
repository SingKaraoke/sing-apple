import Foundation
import Testing
@testable import SingCore

private func song(_ lines: Int, gap: Double = 1, length: Double = 3, duet: Bool = false, start: Double = 10) -> Lyrics {
    var t = start
    let all = (0..<lines).map { i -> LyricLine in
        let words = ["mot\(i)", "lumière", "pendant", "quelque\(i)", "temps\(i)"]
        let l = LyricLine(id: i, start: t, end: t + length, agent: duet ? (i % 2 == 0 ? "v1" : "v2") : nil, segments: WordTimingEstimator.segments(words: words, start: t, end: t + length))
        t += length + gap
        return l
    }
    return Lyrics(kind: .word, source: .manual, agents: duet ? [Agent(id: "v1"), Agent(id: "v2")] : [], lines: all)
}

private func melody(_ l: Lyrics) -> PitchTrack { PitchTrack(notes: l.lines.map { PitchNote(start: $0.start, end: $0.end, midi: 60) }) }
private let good = TurnMeasure(coverage: 0.9, pitch: 0.9), bad = TurnMeasure(coverage: 0.1, pitch: 0)

private func names(_ n: Int) -> [String] { (0..<n).map { "p\($0)" } }
private func player(_ i: Int, team: String? = nil) -> ShowPlayer { ShowPlayer(id: "p\(i)", name: "P\(i)", colorHex: "#FFB547", teamID: team) }

struct ShowRelayTests {
    @Test func neverCutsALineNorTwiceInARowAndSharesTheSong() throws {
        for seed in UInt64(1)...40 {
            for n in [2, 3, 5, 9, 20] {
                let l = song(60)
                var e = try #require(RelayEngine(lyrics: l, players: names(n), settings: ShowSettings(), elimination: false, seed: seed))
                #expect(e.sections.first?.firstLine == 0 && e.sections.last?.lastLine == 59)
                for (a, b) in zip(e.sections, e.sections.dropFirst()) { #expect(b.firstLine == a.lastLine + 1) }
                #expect(e.sections.allSatisfy { (1...3).contains($0.lines) })
                var last: String?
                while let t = e.draw(available: Set(names(n))) {
                    #expect(t.playerIDs.count == 1 && t.playerIDs[0] != last)
                    last = t.playerIDs[0]
                    e.judge(t.index, [t.playerIDs[0]: good])
                }
                #expect(e.over)
                let sung = names(n).map { e.linesSung[$0] ?? 0 }
                #expect(sung.min()! > 0, "everyone sings (seed \(seed), \(n) players)")
                #expect(sung.max()! - sung.min()! <= 6)
            }
        }
    }

    @Test func overlappingLinesStayTogether() throws {
        var l = song(12)
        l.lines[4].end = l.lines[5].start + 1
        let e = try #require(RelayEngine(lyrics: l, players: names(3), settings: ShowSettings(), elimination: false, seed: 3))
        #expect(!e.sections.contains { $0.lastLine == 4 })
    }

    @Test func announcesThreeSecondsAheadOrDuringThePreviousLine() throws {
        var s = ShowSettings(); s.relayMaxLines = 1
        var wide = try #require(RelayEngine(lyrics: song(8, gap: 5), players: names(2), settings: s, elimination: false, seed: 1))
        _ = wide.draw(available: Set(names(2)))
        #expect(wide.announceAt == wide.sections[1].start - 3)
        var tight = try #require(RelayEngine(lyrics: song(8, gap: 0.1, length: 2), players: names(2), settings: s, elimination: false, seed: 1))
        _ = tight.draw(available: Set(names(2)))
        let at = try #require(tight.announceAt)
        #expect(at > tight.sections[0].start && at < tight.sections[0].end)
    }

    @Test func threeFailuresEndTheSong() throws {
        var e = try #require(RelayEngine(lyrics: song(30), players: names(3), settings: ShowSettings(), elimination: false, seed: 5))
        let all = Set(names(3))
        for k in 0..<4 { let r1 = e.draw(available: all); let t = try #require(r1); e.judge(t.index, [t.playerIDs[0]: good]); #expect(e.chain == k + 1) }
        for left in [2, 1, 0] { let r2 = e.draw(available: all); let t = try #require(r2); e.judge(t.index, [t.playerIDs[0]: bad]); #expect(e.lives == left) }
        #expect(e.over && e.bestChain == 4 && e.chain == 0)
        let r3 = e.draw(available: all)
        #expect(r3 == nil)
        #expect(e.points.values.reduce(0, +) > 0)
    }

    @Test func eliminationKeepsTwoForADuel() throws {
        for n in 3...12 {
            var e = try #require(RelayEngine(lyrics: song(60), players: names(n), settings: ShowSettings(), elimination: true, seed: UInt64(n)))
            var last: String?
            while let t = e.draw(available: Set(names(n))) {
                #expect(t.playerIDs.allSatisfy(e.alive.contains))
                if t.kind == "solo" { #expect(t.playerIDs[0] != last); last = t.playerIDs[0] } else { last = nil }
                if t.kind == "duel" { #expect(t.playerIDs.count == 2) }
                // p0 is always the least accurate of those left, then p1…
                e.judge(t.index, Dictionary(uniqueKeysWithValues: t.playerIDs.map { ($0, TurnMeasure(coverage: 0.5, pitch: Double(Int($0.dropFirst())!) / 20)) }))
            }
            #expect(e.alive.count == 2 && e.over)
            #expect(e.finishOrder.first == "p\(n - 1)" && e.finishOrder.last == "p0")
            #expect(e.turns.last?.kind == "duel")
        }
        #expect(RelayEngine(lyrics: song(60), players: names(2), settings: ShowSettings(), elimination: true, seed: 1) == nil)
        #expect(RelayEngine(lyrics: song(5), players: names(6), settings: ShowSettings(), elimination: true, seed: 1) == nil)
    }

    @Test func aLostMicPassesTheTurnOn() throws {
        var e = try #require(RelayEngine(lyrics: song(20), players: names(3), settings: ShowSettings(), elimination: false, seed: 9))
        let r4 = e.draw(available: Set(names(3)))
        let t = try #require(r4)
        let r5 = e.redraw(available: Set(names(3)).subtracting(t.playerIDs))
        let other = try #require(r5)
        #expect(other.index == t.index && other.playerIDs != t.playerIDs)
        #expect(e.linesSung[t.playerIDs[0]] == nil)
    }

    @Test func measuresWhatWasSung() {
        let l = song(4), m = melody(l)
        var right = ScoreKeeper(), off = ScoreKeeper(), quiet = ScoreKeeper()
        for t in stride(from: 9.0, to: 26, by: 0.033) {
            right.add(time: t, sungMidi: 72.3, level: 0.5)
            off.add(time: t, sungMidi: 65, level: 0.5)
            quiet.add(time: t, sungMidi: nil, level: 0)
        }
        let s = l.lines[1]
        #expect(right.measure(track: m, from: s.start, to: s.end, tolerance: 1).passes("hard"))
        #expect(!off.measure(track: m, from: s.start, to: s.end, tolerance: 1).passes("easy"))
        #expect(!quiet.measure(track: m, from: s.start, to: s.end, tolerance: 1).passes("easy"))
        #expect(right.measure(track: nil, from: s.start, to: s.end, tolerance: 1).passes("normal"))
    }
}

struct ShowBattleTests {
    @Test func pointsAddUpToTenThousand() {
        let l = song(20), m = melody(l)
        var perfect = BattleMeter(track: m, lyrics: l, voice: nil), silent = perfect, half = perfect
        for t in stride(from: 0.0, to: 100, by: 0.033) {
            perfect.add(time: t, sung: 60, track: m, lyrics: l, tolerance: 1)
            silent.add(time: t, sung: nil, track: m, lyrics: l, tolerance: 1)
            half.add(time: t, sung: t < 50 ? 60 : nil, track: m, lyrics: l, tolerance: 1)
        }
        #expect(perfect.points > 9_800 && perfect.points <= 10_000)
        #expect(silent.points == 0 && silent.accuracy == 0)
        #expect((4_500...5_500).contains(half.points))
    }

    @Test func aDuetOnlyCountsItsOwnPart() {
        let l = song(20, duet: true), m = melody(l)
        var both = BattleMeter(track: m, lyrics: l, voice: "v1"), other = BattleMeter(track: m, lyrics: l, voice: "v2")
        for t in stride(from: 0.0, to: 100, by: 0.033) {
            let mine = l.lines.contains { $0.agent == "v1" && t >= $0.start && t <= $0.end }
            both.add(time: t, sung: 60, track: m, lyrics: l, tolerance: 1)
            other.add(time: t, sung: mine ? 60 : nil, track: m, lyrics: l, tolerance: 1)
        }
        #expect(both.points > 9_800)
        #expect(other.points < 200)
    }

    @Test func teamsAverageTheirMembers() {
        let teams = Array(ShowTeam.presets.prefix(2))
        let players = [player(0, team: "t1"), player(1, team: "t1"), player(2, team: "t1"), player(3, team: "t2")]
        let r = ShowTeams.teamRanking(teams, players: players, points: ["p0": 9000, "p1": 3000, "p2": 3000, "p3": 6000])
        #expect(r.map(\.id) == ["t2", "t1"] && r.map(\.points) == [6000, 5000])
        let counted = ShowTeams.teamRanking(teams, players: players, points: ["p0": 9000, "p3": 6000], counting: ["p0", "p3"])
        #expect(counted.first?.id == "t1" && counted.first?.points == 9000)
        let ties = ShowTeams.rank([("a", "", "", 5), ("b", "", "", 5), ("c", "", "", 1)])
        #expect(ties.map(\.place) == [1, 1, 3])
    }

    @Test func teamsAreDealtEvenly() {
        for n in 2...20 {
            for k in 2...4 {
                var rng = SeededRandom(seed: UInt64(n * k))
                let teams = Array(ShowTeam.presets.prefix(k))
                let dealt = ShowTeams.deal((0..<n).map { player($0) }, teams: teams, rng: &rng)
                let sizes = teams.map { t in dealt.count { $0.teamID == t.id } }
                #expect(sizes.max()! - sizes.min()! <= 1 && sizes.reduce(0, +) == n)
            }
        }
        var rng = SeededRandom(seed: 1)
        let kept = ShowTeams.deal([player(0, team: "t2"), player(1), player(2)], teams: Array(ShowTeam.presets.prefix(2)), rng: &rng)
        #expect(kept[0].teamID == "t2")
    }

    @Test func duetPartsFollowTheTeams() {
        let teams = Array(ShowTeam.presets.prefix(2))
        let parts = BattleParts.assign([player(0, team: "t1"), player(1, team: "t2"), player(2, team: "t1")], teams: teams, lyrics: song(6, duet: true))
        #expect(parts == ["p0": "v1", "p1": "v2", "p2": "v1"])
        #expect(BattleParts.assign([player(0), player(1)], teams: [], lyrics: song(6)).isEmpty)
    }
}

struct ShowBlindTests {
    func pool(_ n: Int = 24) -> [BlindCandidate] {
        (0..<n).map { i in
            var l = song(24, start: i % 3 == 0 ? 14 : 3)
            for k in l.lines.indices where k > 12 && k < 20 { l.lines[k].start += 8; l.lines[k].end += 8 }
            let s = SongSummary(id: Int64(i + 1), title: "Titre \(i)", artist: "Artiste \(i % 5)", durationMs: 200_000, year: 1980 + i, genre: i % 2 == 0 ? "Pop" : "Rock", language: i % 4 == 0 ? "en" : "fr", readiness: .ready)
            return BlindCandidate(song: s, lyrics: l, layersStart: i % 2 == 0 ? 40 : nil)
        }
    }

    @Test func versionsOfASongAreTheSame() {
        #expect(BlindPlanner.base("Le Phare (Live)") == BlindPlanner.base("Le phare - Remastered 2011"))
        #expect(BlindPlanner.base("Le Phare [Karaoke] (Version)") == BlindPlanner.base("Le Phare"))
        #expect(BlindPlanner.base("(Tout) seul") != BlindPlanner.base("Le Phare"))
        #expect(!BlindPlanner.base("(Live)").isEmpty)
    }

    @Test func questionsNeverRepeatAndUseEveryKind() {
        for seed in UInt64(1)...20 {
            var rng = SeededRandom(seed: seed)
            let first = BlindPlanner.plan(pool(), settings: ShowSettings(), count: 10, used: [], rng: &rng)
            #expect(first.count == 10)
            #expect(Set(first.map(\.song.id)).count == 10)
            #expect(Set(first.map(\.kind)) == Set(BlindKind.allCases))
            let used = Set(first.map(\.song.id))
            let second = BlindPlanner.plan(pool(), settings: ShowSettings(), count: 20, used: used, rng: &rng)
            #expect(second.allSatisfy { !used.contains($0.song.id) } && second.count <= 14 && !second.isEmpty)
            for q in first + second {
                #expect(q.choices.count == 4 && Set(q.choices.map { QuizJudge.normalize($0.title) }).count == 4)
                #expect(q.until > q.from)
                if q.kind == .layers { #expect(q.song.id % 2 == 1) }
                if q.kind == .missingWords {
                    #expect(q.line?.contains("___") == true)
                    #expect(q.choices[q.correct].title == q.answer.lowercased())
                } else {
                    #expect(q.choices[q.correct].title == q.song.title)
                }
            }
        }
    }

    @Test func anotherVersionIsNeverAWrongAnswerNorAskedAgain() {
        var p = pool(8)
        var live = p[0]; live.song.id = 99; live.song.title = p[0].song.title + " (Live)"
        p.append(live)
        for seed in UInt64(1)...20 {
            var rng = SeededRandom(seed: seed)
            let t = BlindPlanner.titles(for: p[0], pool: p, rng: &rng)!
            #expect(!t.choices.contains { $0.title == live.song.title })
            let q = BlindPlanner.plan(p, settings: ShowSettings(), count: 9, used: [1], rng: &rng)
            #expect(!q.contains { $0.song.id == 99 })
        }
    }

    @Test func aSmallLibraryGivesNoFalseChoices() {
        var rng = SeededRandom(seed: 1)
        var s = ShowSettings(); s.blindKinds = ["intro", "riff"]
        #expect(BlindPlanner.plan(pool(3), settings: s, count: 5, used: [], rng: &rng).isEmpty)
    }

    func engine(_ mode: BlindAnswerMode, players n: Int = 3, aloud: Bool = false, kinds: [BlindKind] = BlindKind.allCases) -> BlindEngine {
        var rng = SeededRandom(seed: 4)
        var s = ShowSettings(); s.buzzerAloud = aloud; s.blindKinds = kinds.map(\.rawValue)
        return BlindEngine(questions: BlindPlanner.plan(pool(), settings: s, count: 6, used: [], rng: &rng), players: names(n), settings: s, mode: mode)
    }

    @Test func fasterIsWorthMoreAndStreaksPay() {
        var e = engine(.choices)
        #expect(e.value(at: 0) >= e.value(at: 10))
        let q = e.question!
        let r6 = e.answer("p0", choice: q.correct, elapsed: 1)
        #expect(r6)
        let r7 = e.answer("p1", choice: q.correct, elapsed: 15)
        #expect(r7)
        let r8 = e.answer("p2", choice: (q.correct + 1) % 4, elapsed: 1)
        #expect(r8)
        let r9 = e.answer("p0", choice: 0, elapsed: 2)
        #expect(!r9, "one answer each")
        #expect(e.allAnswered(present: ["p0", "p1", "p2"]))
        e.reveal()
        #expect(e.scores["p2"] == nil && e.scores["p0"]! >= e.scores["p1"]!)
        #expect(e.fastest?.player == "p0")
        let r10 = e.answer("p1", choice: 0, elapsed: 1)
        #expect(!r10, "closed once revealed")
        let r11 = e.next()
        #expect(r11)
        let before = e.scores["p0"]!
        e.answer("p0", choice: e.question!.correct, elapsed: 0)
        let value = e.value(at: 0)
        e.reveal()
        #expect(e.scores["p0"] == before + value + 100)
    }

    @Test func layersFall() {
        var e = engine(.choices, kinds: [.layers])
        #expect((0..<4).map { e.setLayer($0); return e.value(at: 3) } == [1000, 700, 400, 200])
    }

    @Test func theEarliestBuzzWinsWhateverArrivesFirst() {
        var e = engine(.buzzer)
        let open = Date.now, now = open.addingTimeInterval(5)
        let r12 = e.buzz("p1", at: open.addingTimeInterval(4.9), openedAt: open, now: now)
        #expect(r12)
        let r13 = e.buzz("p0", at: open.addingTimeInterval(4.8), openedAt: open, now: now.addingTimeInterval(0.1))
        #expect(r13)
        // Dates that cannot be true are replaced by the arrival.
        let r14 = e.buzz("p2", at: open.addingTimeInterval(-60), openedAt: open, now: now.addingTimeInterval(0.12))
        #expect(r14)
        let r15 = e.settleBuzz(elapsed: 4.8)
        #expect(r15 == "p0")
        #expect(!e.mayBuzz("p1"), "one at a time")
        let r16 = e.answerBuzz("p1", choice: e.question!.correct)
        #expect(r16 == nil)
        let r17 = e.answerBuzz("p0", choice: (e.question!.correct + 1) % 4)
        #expect(r17 == false)
        #expect(!e.mayBuzz("p0") && e.mayBuzz("p1"))
        let r18 = e.buzz("p1", at: nil, openedAt: open, now: now)
        #expect(r18)
        let r19 = e.settleBuzz(elapsed: 6)
        #expect(r19 == "p1")
        let r20 = e.answerBuzz("p1", right: true)
        #expect(r20 == true)
        e.reveal()
        #expect(e.scores.keys.sorted() == ["p1"])
    }

    @Test func everyoneWrongEndsTheQuestion() {
        var e = engine(.buzzer, players: 2)
        for p in names(2) {
            e.buzz(p, at: nil, openedAt: .now, now: .now)
            _ = e.settleBuzz(elapsed: 1)
            _ = e.answerBuzz(p, right: false)
        }
        #expect(e.everyoneOut(present: Set(names(2))))
    }

    @Test func singingDoublesOnlyWhenRight() {
        for right in [true, false] {
            var e = engine(.choices)
            e.answer("p1", choice: e.question!.correct, elapsed: 1)
            e.answer("p0", choice: e.question!.correct, elapsed: 3)
            e.reveal()
            let won = e.scores["p0"]!
            let r21 = e.offerSong(to: ["p0"])
            #expect(r21 == "p0", "the quickest with a mic")
            e.sang(right: right)
            e.sang(right: true)
            #expect(e.scores["p0"] == (right ? won * 2 : won))
        }
    }

    /// The whole encoded state, as any device receives it, before the reveal.
    @Test func theAnswerNeverLeavesTheMacBeforeTheReveal() throws {
        for mode in BlindAnswerMode.allCases {
            for aloud in [false, true] {
                var e = engine(mode, aloud: aloud)
                repeat {
                    let q = try #require(e.question)
                    func encoded() throws -> String {
                        var live = LiveState(mode: .show)
                        var s = ShowState(kind: .blind, segment: .blind, phase: .question, players: [player(0), player(1), player(2)])
                        s.blind = e.state(elapsed: 2)
                        s.ranking = ShowTeams.ranking(s.players, points: e.scores)
                        live.show = s
                        return String(decoding: try SingProtocol.encoder().encode(live), as: UTF8.self)
                    }
                    func check(_ text: String, choices: Bool) {
                        let title = q.kind == .missingWords ? q.answer.lowercased() : q.song.title
                        if choices { #expect(text.contains("\"choices\":")) } else { #expect(!text.contains("\"choices\":")); if q.kind != .missingWords { #expect(!text.contains("\"\(title)\"")) } }
                        #expect(!text.contains("\"correct\"") && !text.contains("\"answer\"") && !text.contains("\"song\"") && !text.contains("\"gained\""))
                    }
                    check(try encoded(), choices: mode == .choices)
                    if mode == .choices {
                        e.answer("p0", choice: q.correct, elapsed: 2)
                        check(try encoded(), choices: true)
                    } else {
                        e.buzz("p0", at: nil, openedAt: .now, now: .now)
                        _ = e.settleBuzz(elapsed: 2)
                        check(try encoded(), choices: !e.aloud)
                        _ = e.answerBuzz("p0", choice: (q.correct + 1) % 4)
                        check(try encoded(), choices: false)
                    }
                    e.reveal()
                    #expect(try encoded().contains("\"correct\""))
                } while e.next()
            }
        }
    }
}

struct ShowEveningTests {
    let all: Set<ShowSegmentKind> = Set(ShowSegmentKind.allCases)

    @Test func programmesFillTheTimeAndAlternate() {
        for minutes in [30, 60, 90] {
            for k in 2...4 {
                for seed in UInt64(1)...10 {
                    for mics in [true, false] {
                        var rng = SeededRandom(seed: seed)
                        let teams = Array(ShowTeam.presets.prefix(k))
                        let p = ShowProgram.build(minutes: minutes, teams: teams, available: mics ? all : all.subtracting([.battle]), everyoneHasMic: mics, rng: &rng)
                        let time = p.reduce(0) { $0 + ShowProgram.minutes($1.kind) }
                        #expect(abs(time - minutes) <= 8, "\(minutes) min, \(k) teams: \(p.map(\.kind))")
                        #expect(Set(p.filter { $0.kind == .solo }.compactMap(\.teamID)) == Set(teams.map(\.id)))
                        #expect(p.last?.finale == true && p.dropLast().allSatisfy { !$0.finale })
                        #expect(Set(p.map(\.id)).count == p.count)
                        if minutes >= 60 { for (a, b) in zip(p, p.dropFirst()) { #expect(a.kind != b.kind, "\(p.map(\.kind))") } }
                        if !mics { #expect(p.contains { $0.kind == .relay } && !p.contains { $0.kind == .battle }) }
                    }
                }
            }
        }
    }

    func evening() -> EveningEngine {
        EveningEngine(segments: [.init(id: "s1", kind: .blind), .init(id: "s2", kind: .solo, teamID: "t1"), .init(id: "s3", kind: .battle)], teams: Array(ShowTeam.presets.prefix(2)), settings: ShowSettings())
    }

    @Test func ranksGivePointsAndTheFinaleCountsDouble() {
        var e = evening()
        e.close(ranking: ShowTeams.rank([("t1", "", "", 4000), ("t2", "", "", 900)]))
        #expect(e.points == ["t1": 10, "t2": 6])
        e.close(ranking: ShowTeams.rank([("t1", "", "", 80)]))
        #expect(e.gained == ["t1": 8] && e.points["t1"] == 18)
        #expect(e.current?.finale == true)
        e.close(ranking: ShowTeams.rank([("t2", "", "", 7000), ("t1", "", "", 0)]))
        #expect(e.gained == ["t2": 20, "t1": 0])
        #expect(e.over && e.board.first?.id == "t2")
    }

    @Test func theHostEditsOnlyWhatIsToCome() {
        var e = evening()
        let r22 = e.remove("s1", playing: true)
        #expect(!r22)
        let r23 = e.move("s3", to: 1, playing: true)
        #expect(r23)
        #expect(e.segments.map(\.id) == ["s1", "s3", "s2"] && e.segments.last?.finale == true && !e.segments[1].finale)
        let r24 = e.replace("s2", with: .relay, playing: true)
        #expect(r24 && e.segments[2].kind == .relay)
        let r25 = e.add(.ensemble)
        #expect(r25 && e.segments.count == 4 && e.segments.last?.id == "s2")
        let r26 = e.remove("s3", playing: true)
        #expect(r26)
        e.skip()
        #expect(e.index == 1 && e.segments[0].skipped && e.points.isEmpty)
    }

    @Test func everybodySingsBeforeTheEnd() {
        var e = evening()
        e.skip(); e.skip()
        e.heard("p0", accuracy: 70)
        e.makeEveryoneSing(["p0", "p1"], finaleSingsAll: true, relay: true)
        #expect(e.current?.kind == .battle)
        e.makeEveryoneSing(["p0", "p1"], finaleSingsAll: false, relay: true)
        #expect(e.current?.kind == .relay && e.segments.last?.kind == .battle && e.segments.last?.finale == true)
    }

    @Test func trophiesAndResume() throws {
        var e = evening()
        e.heard("p0", accuracy: 60); e.heard("p1", accuracy: 90); e.heardChain(7); e.heardFastest("p0", seconds: 1.25)
        let t = e.trophies([player(0), player(1)])
        #expect(t.map(\.kind) == ["singer", "chain", "fastest"] && t[0].name == "P1" && t[1].value == 7 && t[2].value == 1250)
        let back = try JSONDecoder().decode(EveningEngine.self, from: JSONEncoder().encode(e))
        #expect(back.segments == e.segments && back.trophies([player(0), player(1)]) == t)
    }
}

struct ShowContractTests {
    @Test func settingsSurviveOlderScreensAndPartialJSON() throws {
        let s = try JSONDecoder().decode(ShowSettings.self, from: Data(#"{"relayLives":5,"layerPoints":[1],"blindAnswer":"future"}"#.utf8))
        var want = ShowSettings(); want.relayLives = 5
        #expect(s == want)
        var all = SingSettings(); all.show.eveningMinutes = 90
        #expect(try SingProtocol.decoder().decode(SingSettings.self, from: SingProtocol.encoder().encode(all)) == all)
    }

    @Test func messagesRoundTrip() throws {
        let messages: [(ClientMessage, String)] = [
            (.showStart(ShowSetup(kind: .relay, players: [player(0)], elimination: true)), ##"{"data":{"elimination":true,"kind":"relay","players":[{"colorHex":"#FFB547","id":"p0","name":"P0"}],"teams":[]},"type":"showStart"}"##),
            (.showResume, #"{"data":{},"type":"showResume"}"#),
            (.showJoin(.init(singerID: 3)), #"{"data":{"singerID":3},"type":"showJoin"}"#),
            (.showLeave(playerID: "p0"), #"{"data":{"playerID":"p0"},"type":"showLeave"}"#),
            (.showTeam(.init(playerID: "p0", teamID: "t2")), #"{"data":{"playerID":"p0","teamID":"t2"},"type":"showTeam"}"#),
            (.showAnswer(.init(choice: 2, playerID: "p0", index: 4)), #"{"data":{"choice":2,"index":4,"playerID":"p0"},"type":"showAnswer"}"#),
            (.showBuzz(.init(at: 1000, playerID: "p0", index: 4)), #"{"data":{"at":1000,"index":4,"playerID":"p0"},"type":"showBuzz"}"#),
            (.showJudge(right: true), #"{"data":{"right":true},"type":"showJudge"}"#),
            (.showSing(.init(yes: false, playerID: "p0")), #"{"data":{"playerID":"p0","yes":false},"type":"showSing"}"#),
            (.showControl(.next), #"{"data":{"command":"next"},"type":"showControl"}"#),
            (.showProgram(.init(action: "replace", segmentID: "s2", kind: .relay)), #"{"data":{"action":"replace","kind":"relay","segmentID":"s2"},"type":"showProgram"}"#),
        ]
        for (m, text) in messages {
            #expect(String(decoding: try SingProtocol.encoder().encode(m), as: UTF8.self) == text)
            let again = try SingProtocol.decoder().decode(ClientMessage.self, from: Data(text.utf8))
            #expect(String(decoding: try SingProtocol.encoder().encode(again), as: UTF8.self) == text)
        }
        // A phone page sends no teams, and older apps no live battle.
        _ = try SingProtocol.decoder().decode(ClientMessage.self, from: Data(#"{"type":"showStart","data":{"kind":"blind","players":[]}}"#.utf8))
        _ = try SingProtocol.decoder().decode(ClientMessage.self, from: Data(#"{"type":"enqueue","data":{"songID":1,"singerIDs":[],"playNext":false}}"#.utf8))
    }

    /// The Android tests read the same file: run with SING_FIXTURES=<folder> to write it again.
    @Test func fixture() throws {
        var live = LiveState(mode: .show)
        var s = ShowState(gameID: "g1", kind: .evening, segment: .relay, phase: .singing, phaseStartedAt: Date(timeIntervalSince1970: 1_800_000_000),
                          players: [player(0, team: "t1"), player(1, team: "t2")], teams: Array(ShowTeam.presets.prefix(2)))
        s.song = QuizSong(id: 7, title: "Le Phare de minuit", artist: "Les Lampions")
        s.relay = ShowRelayState(current: ShowTurn(index: 2, playerIDs: ["p0"], startMs: 1000, endMs: 4000, kind: "solo"), next: ShowTurn(index: 3, playerIDs: ["p1"], startMs: 5000, endMs: 9000, kind: "solo"),
                                 chain: 3, bestChain: 5, points: 420, lives: 2, last: ShowTurnResult(index: 1, playerID: "p1", passed: true, accuracy: 88, points: 98))
        s.battle = ShowBattleState(voices: ["p0": "v1"], silent: ["p1"])
        var b = ShowBlindState(index: 1, total: 10, kind: .layers, mode: .choices, value: 700)
        b.layer = 1; b.layerPoints = [1000, 700, 400, 200]; b.choices = [ShowChoice(id: 0, title: "Un", detail: "Deux")]; b.answered = ["p0"]
        s.blind = b
        s.evening = ShowEveningState(segments: [ShowSegment(id: "s1", kind: .solo, teamID: "t1", done: true), ShowSegment(id: "s2", kind: .relay, finale: true)], index: 1,
                                     board: [ShowRank(id: "t1", name: "Les Lampions", colorHex: "#FFB547", points: 10, place: 1)], gained: ["t1": 10], trophies: [ShowTrophy(kind: "chain", name: "", colorHex: "#FFC145", value: 5)])
        s.ranking = ShowTeams.ranking(s.players, points: ["p0": 300, "p1": 120])
        s.micless = ["p1"]
        live.show = s
        live.showResumable = false
        let data = try SingProtocol.encoder().encode(live)
        #expect(try SingProtocol.decoder().decode(LiveState.self, from: data).show == s)
        if let dir = ProcessInfo.processInfo.environment["SING_FIXTURES"] { try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("show_state.json")) }
    }
}

extension LiveState {
    init(mode: AppMode) { self.init(); self.mode = mode }
}
