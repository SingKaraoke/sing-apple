import Foundation
import Testing
@testable import SingCore
@testable import SingHost
import SingClient

@MainActor
@Suite(.serialized)
struct QuizHostTests {
    @Test func modesSuspendAndStats() async throws {
        let paths = tempPaths()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let port = Int.random(in: 51000..<52000)
        let host = try HostController(paths: paths, modelURL: paths.models.appendingPathComponent("none.mlmodelc"), port: port, advertise: false)
        host.settings.playback.micEnabled = false
        await host.start()

        var state = await host.liveState()
        #expect(state.mode == nil)
        #expect(state.quizResumable == false)
        #expect(state.effectiveMode == nil)

        var pad = SingAPIClient(endpoint: ServerEndpoint(name: "test", host: "127.0.0.1", port: port))
        pad.token = try await pad.pair(code: host.hostCode, deviceName: "Host", deviceModel: "t").token
        #expect(try await pad.quizStats().games == 0)

        host.setMode(.quiz)
        #expect(host.mode == .quiz)
        #expect(host.settings.system.lastMode == "quiz")
        await #expect(throws: ErrorBody.self) {
            try await host.quizStart(QuizSetup(format: .match, players: [QuizPlayer(name: "Léa", colorHex: "#FFB547")]), pad: nil)
        }

        let lea = QuizPlayer(id: "lea", name: "Léa", colorHex: "#FFB547")
        let tom = QuizPlayer(id: "tom", name: "Tom", colorHex: "#7BE07B")
        let engine = QuizEngine(setup: QuizSetup(format: .match, players: [lea, tom], seed: 7), settings: host.settings.quiz)
        host.quiz = engine
        host.quizGameRow = await host.insertQuizGame(engine)
        #expect(host.quizGameRow != nil)
        state = await host.liveState()
        #expect(state.quiz?.gameID == engine.state.gameID)

        host.setMode(.karaoke)
        #expect(host.quiz == nil)
        #expect(host.quizSuspended?.state.suspended == true)
        state = await host.liveState()
        #expect(state.quizResumable == true)
        #expect(state.quiz == nil)

        host.quizSuspended = nil
        host.quiz = engine
        let logs = [
            QuizRoundLog(playerID: "lea", songID: nil, level: 10, theme: "Amour", expected: ["je", "t'aime"], answered: ["je", "t'aime"], verdicts: [true, true], jokers: [], secondsToLock: 3, right: true, points: 10),
            QuizRoundLog(playerID: "lea", songID: nil, level: 20, theme: "Les années 80", expected: ["encore", "une", "fois"], answered: ["encore", "", "fois"], verdicts: [true, false, true], jokers: [.initiales], secondsToLock: 6, right: false, points: 0),
        ]
        host.saveQuizRounds(logs, engine)
        host.finishQuizGame(engine)
        try await Task.sleep(for: .milliseconds(500))
        let stats = try await pad.quizStats()
        #expect(stats.games == 1)
        #expect(stats.rounds == 2)
        #expect(stats.jokersUsed == 1)
        #expect(abs(stats.wordAccuracy - 0.8) < 0.01)
        #expect(stats.favouriteThemes.contains { $0.name == "Amour" })
    }
}
