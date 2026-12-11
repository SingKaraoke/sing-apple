import Foundation
import Testing
@testable import SingCore

/// Payloads shared with the Android app. With SING_FIXTURES set to a folder, the Swift encodings are written there
/// for sing-android's ContractTest; the client messages below are the exact strings the Kotlin side sends.
struct QuizContractTests {
    static func sampleState() -> QuizState {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        var s = QuizState(gameID: "g1", phase: .reveal, phaseStartedAt: at, format: .match,
                          players: [QuizPlayer(id: "a", name: "Ana", emoji: "🎤", colorHex: "#FFB547", singerIDs: [1], padID: "pad-1"),
                                    QuizPlayer(id: "b", name: "Bob", colorHex: "#7BE07B", singerIDs: [2], micSourceID: "usb-1")],
                          levels: [10, 20])
        s.scores = ["a": 20, "b": 10]
        s.currentPlayerIDs = ["a", "b"]
        s.ladder = [QuizLevelResult(level: 10, theme: "Amour", right: true), QuizLevelResult(level: 20)]
        s.round = 2
        s.themes = [QuizTheme(id: "t1", name: "Amour", kind: "keyword", symbol: "heart", count: 12, points: 30)]
        s.chosenThemeID = "t1"
        s.song = QuizSong(id: 42, title: "Chanson", artist: "Artiste", year: 1985, hasArtwork: true, palette: ["#112233"])
        s.blank = QuizBlank(wordCount: 3, letterCounts: [2, 5, 4], masks: ["__", "_____", "____"], startMs: 61_500, hints: [QuizHint(index: 0, text: "je", kind: "word")])
        s.guesses = ["a": QuizGuess(words: ["je", "t'aime", "fort"], locked: true, lockedAt: at, secondsToLock: 4.5)]
        s.verdicts = ["a": [true, true, false]]
        s.expectedWords = ["je", "t'aime", "encore"]
        s.revealedCount = 2
        s.jokersLeft = ["a": QuizJokerCounts(deuxMots: 0, initiales: 1, reecoute: 99)]
        s.timerEndsAt = at
        s.champion = QuizChampion(playerID: "a", name: "Ana", colorHex: "#FFB547", singerIDs: [1], streak: 2, bestStreak: 3, cagnotte: 5000)
        s.listening = ["a": false]
        s.recognition = QuizRecognition(available: true, locale: "fr-FR", typingOnly: false, installing: 0.5)
        s.lines = [LyricLine(id: 0, start: 60, end: 62, segments: [LyricSegment(text: "on", start: 60, end: 60.4)])]
        s.blankLineIndex = 0
        s.clock = QuizClock(positionMs: 61_000, at: at, running: true)
        s.roundPoints = ["a": 20]
        s.title = "Légende"
        s.winnerIDs = ["a"]
        s.duelWords = 4
        s.event = QuizEvent(kind: "streak", playerID: "a", text: "Série de 3 !", at: at)
        s.stage = .common
        s.holderID = "a"
        s.turn = 4
        s.songChoices = [QuizSong(id: 7, title: "Autre", artist: "Groupe")]
        s.turnOrder = ["b", "a"]
        s.isolatedIDs = ["b"]
        s.segment = 1
        s.segmentWords = [5, 6, 4]
        s.bellRang = true
        s.finaleStep = 2
        s.finaleSecured = 2000
        s.finaleValues = [1000, 2000, 5000, 10000, 20000]
        s.doubleOffered = false
        s.banks = ["a": 5000, "b": 0]
        return s
    }

    static let clientMessages: [String] = [
        ##"{"type":"setMode","data":{"mode":"quiz"}}"##,
        ##"{"type":"quizStart","data":{"format":"match","players":[{"id":"a","name":"Ana","colorHex":"#FFB547","singerIDs":[1],"padID":"pad-1"},{"id":"b","name":"Bob","colorHex":"#7BE07B","singerIDs":[2]}],"strictness":"lenient","answerSeconds":30.0,"finale":true}}"##,
        ##"{"type":"quizResume","data":{}}"##,
        ##"{"type":"quizChooseTheme","data":{"themeID":"t1"}}"##,
        ##"{"type":"quizChooseTheme","data":{"themeID":"song-42"}}"##,
        ##"{"type":"quizGuess","data":{"words":["je","t'aime"],"playerID":"a"}}"##,
        ##"{"type":"quizEditWord","data":{"index":1,"text":"fort","playerID":"a"}}"##,
        ##"{"type":"quizResing","data":{"playerID":"a"}}"##,
        ##"{"type":"quizLock","data":{}}"##,
        ##"{"type":"quizJoker","data":{"kind":"initiales","playerID":"a"}}"##,
        ##"{"type":"quizFinale","data":{"play":true}}"##,
        ##"{"type":"quizOverride","data":{"playerID":"a","index":2,"correct":true}}"##,
        ##"{"type":"quizControl","data":{"command":"pause"}}"##,
        ##"{"type":"quizClaim","data":{"playerID":"b"}}"##,
    ]

    @Test func clientMessagesFromAndroidDecode() throws {
        for m in Self.clientMessages {
            #expect(throws: Never.self, "\(m)") { try SingProtocol.decoder().decode(ClientMessage.self, from: Data(m.utf8)) }
        }
        guard case .quizStart(let setup) = try SingProtocol.decoder().decode(ClientMessage.self, from: Data(Self.clientMessages[1].utf8)) else { Issue.record("quizStart"); return }
        #expect(setup.players[0].padID == "pad-1")
        #expect(setup.strictness == .lenient)
        guard case .quizLock(let p) = try SingProtocol.decoder().decode(ClientMessage.self, from: Data(Self.clientMessages[8].utf8)) else { Issue.record("quizLock"); return }
        #expect(p == nil)
    }

    @Test func fixtures() throws {
        let e = SingProtocol.encoder()
        var live = LiveState()
        live.mode = .quiz
        live.quiz = Self.sampleState()
        live.quizResumable = false
        var settings = SingSettings()
        settings.quiz.strictness = .strict
        settings.quiz.levels = [10, 20, 30]
        settings.system.askModeAtLaunch = false
        settings.system.lastMode = "quiz"
        settings.quiz.replaysPerSong = 2
        let stats = QuizStats(games: 3, rounds: 12, bestScore: 80, bestScorer: "Ana", wordAccuracy: 0.8, roundAccuracy: 0.5, longestStreak: 4, streakHolder: "Ana",
                              favouriteThemes: [RankedName(name: "Amour", count: 3)], topPlayers: [RankedName(name: "Ana", count: 2, colorHex: "#FFB547")], jokersUsed: 2,
                              averageSecondsToLock: 5.5, recent: [QuizGameSummary(id: 1, format: .match, startedAt: Date(timeIntervalSince1970: 1_800_000_000), players: [RankedName(name: "Ana", count: 50)], winner: "Ana", rounds: 5, rightRounds: 4)])
        let files: [(String, Data)] = [
            ("quiz_state.json", try e.encode(live)),
            ("quiz_settings.json", try e.encode(settings)),
            ("quiz_stats.json", try e.encode(stats)),
            ("quiz_transcript.json", try e.encode(ServerMessage.quizTranscript(QuizTranscript(playerID: "a", words: ["je", "t'aime"], final: false)))),
        ]
        for (_, data) in files { #expect(!data.isEmpty) }
        // Games saved with the old formats open as a match.
        #expect(try JSONDecoder().decode(QuizFormat.self, from: Data(#""parcours""#.utf8)) == .parcours)
        #expect(try JSONDecoder().decode(QuizFormat.self, from: Data(#""duel""#.utf8)) == .duel)
        #expect(try SingProtocol.decoder().decode(LiveState.self, from: files[0].1).quiz == Self.sampleState())
        if let dir = ProcessInfo.processInfo.environment["SING_FIXTURES"] {
            for (name, data) in files { try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name)) }
        }
    }
}
