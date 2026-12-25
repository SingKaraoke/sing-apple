import AppKit
import SwiftUI
import Testing
@testable import SingCore
@testable import SingDesign

private let outDir = ProcessInfo.processInfo.environment["SING_SNAPSHOTS"] ?? ""

/// Every TV screen of "Le Grand Show", from made-up states: SING_SNAPSHOTS=<folder> swift test --filter ShowSnapshotTests
@MainActor
@Suite(.enabled(if: !outDir.isEmpty))
struct ShowSnapshotTests {
    let people = [("Léa", "🎤", "#FF8A3D", "t1"), ("Hugo", "🎸", "#7BE07B", "t2"), ("Inès", "🦊", "#FFC145", "t1"), ("Malik", "🕺", "#B28DFF", "t2"), ("Zoé", nil, "#C6F06B", "t1"), ("Camille", "🐙", "#E8D44D", "t2")]
        .enumerated().map { i, p in ShowPlayer(id: "p\(i)", name: p.0, emoji: p.1, colorHex: p.2, singerID: Int64(i + 1), padID: "pad\(i)", teamID: p.3) }
    let teams = Array(ShowTeam.presets.prefix(2))

    func model(_ s: ShowState?) -> TVStageModel {
        let song = SongSummary(id: 1, title: "Le Phare de minuit", artist: "Les Lampions", durationMs: 200_000, readiness: .ready, palette: ["#E4572E", "#F3A712", "#A8C686"])
        let lines = ["Sur la jetée les lampes vacillent", "Le vent du large a pris nos voix", "On danse encore quand tout s'éteint", "Et la marée revient vers toi"].enumerated().map { i, t in
            LyricLine(id: i, start: 10 + Double(i) * 4, end: 13.4 + Double(i) * 4, segments: WordTimingEstimator.segments(words: t.split(separator: " ").map(String.init), start: 10 + Double(i) * 4, end: 13.4 + Double(i) * 4))
        }
        let np = NowPlaying(entry: QueueEntry(song: song, singers: [Singer(id: 1, name: "Léa", colorHex: "#FF8A3D")]), state: s?.phase == .singing ? .playing : .idle)
        var m = TVStageModel(nowPlaying: np, lyrics: Lyrics(kind: .word, source: .manual, lines: lines), upNext: nil, settings: TVDisplaySettings(), artwork: nil, joinURL: "http://192.168.1.2:47800/join?code=123456",
                             guestCode: "123456", preparingProgress: nil, countdownEnd: nil, duration: 200, queuePreview: [])
        m.pitch = PitchTrack(notes: (0..<24).map { PitchNote(start: 9 + Double($0) * 0.7, end: 9.5 + Double($0) * 0.7, midi: 60 + Float($0 % 5)) })
        m.mode = .show
        m.show = s
        return m
    }

    func render(_ name: String, _ s: ShowState?, time: Double = 19.6, _ change: (inout TVStageModel) -> Void = { _ in }) throws {
        var m = model(s)
        change(&m)
        let r = ImageRenderer(content: TVStageView(model: m) { time }.environment(\.singTheme, .ember).environment(\.offscreenRender, true).frame(width: 1920, height: 1080))
        guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { Issue.record("render failed"); return }
        try png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("\(name).png"))
    }

    func state(_ kind: ShowKind, _ seg: ShowSegmentKind, _ phase: ShowPhase, age: Double = 5, timer: Double? = nil, teams on: Bool = true) -> ShowState {
        var s = ShowState(gameID: "g", kind: kind, segment: seg, phase: phase, phaseStartedAt: .now.addingTimeInterval(-age), players: people, teams: on ? teams : [])
        if !on { for i in s.players.indices { s.players[i].teamID = nil } }
        s.timerEndsAt = timer.map { .now.addingTimeInterval($0) }
        let pts = ["p0": 8420, "p1": 7910, "p2": 6300, "p3": 6950, "p4": 5100, "p5": 7400]
        s.ranking = ShowTeams.ranking(s.players, points: pts)
        s.teamRanking = ShowTeams.teamRanking(s.teams, players: s.players, points: pts)
        return s
    }

    @Test func screens() throws {
        try render("show-01-home", nil)
        try render("show-02-lobby", { var s = state(.evening, .blind, .lobby, timer: 14); s.micless = ["p4"]; return s }())
        try render("show-03-lobby-free", state(.battle, .battle, .lobby, timer: 14, teams: false))
        try render("show-04-title", { var s = state(.evening, .relay, .title, timer: 3); s.song = QuizSong(id: 1, title: "Le Phare de minuit", artist: "Les Lampions", palette: ["#E4572E", "#F3A712"]); return s }())
        var relay = state(.relay, .relay, .singing)
        relay.relay = ShowRelayState(current: ShowTurn(index: 3, playerIDs: ["p0"], startMs: 18000, endMs: 21400, kind: "solo"), next: ShowTurn(index: 4, playerIDs: ["p3"], startMs: 22000, endMs: 25400, kind: "solo"),
                                     chain: 7, bestChain: 9, points: 640, lives: 2, maxLives: 3, last: ShowTurnResult(index: 2, playerID: "p1", passed: true, accuracy: 91, points: 151))
        try render("show-05-relay", relay)
        try render("show-06-battle", state(.battle, .battle, .singing)) { m in m.showScores = { nil } }
        try render("show-07-solo", { var s = state(.evening, .solo, .singing); s.singers = ["p1"]; return s }())
        var q = state(.blind, .blind, .question, timer: 13)
        q.blind = ShowBlindState(index: 2, total: 10, kind: .layers, mode: .choices, value: 700)
        q.blind?.layer = 1; q.blind?.layerPoints = [1000, 700, 400, 200]; q.blind?.answered = ["p1", "p3"]
        q.blind?.choices = [ShowChoice(id: 0, title: "Valse des néons", detail: "Clara Sauvage"), ShowChoice(id: 1, title: "Le Phare de minuit", detail: "Les Lampions"), ShowChoice(id: 2, title: "Tango d'avril", detail: "Orchestre Pastis"), ShowChoice(id: 3, title: "Citron électrique", detail: "Nina Volt")]
        try render("show-08-layers", q)
        q.blind?.kind = .helium; q.blind?.layer = nil
        try render("show-09-helium", q)
        q.blind?.kind = .missingWords; q.blind?.line = "Garde la ___ ___ jusqu'au matin"; q.blind?.lineSong = "Le Phare de minuit · Les Lampions"
        q.blind?.choices = ["lumière du", "chanson des", "marée sans", "couleur au"].enumerated().map { ShowChoice(id: $0.offset, title: $0.element) }
        try render("show-10-missing-words", q)
        var buzz = q
        buzz.phase = .buzzed; buzz.timerEndsAt = .now.addingTimeInterval(6); buzz.blind?.mode = .buzzer; buzz.blind?.buzzed = "p1"; buzz.blind?.lockedOut = ["p0"]; buzz.blind?.answered = []
        try render("show-11-buzz", buzz)
        var r = q
        r.phase = .reveal; r.timerEndsAt = nil; r.blind?.kind = .layers
        r.blind?.choices = [ShowChoice(id: 0, title: "Valse des néons", detail: "Clara Sauvage"), ShowChoice(id: 1, title: "Le Phare de minuit", detail: "Les Lampions"), ShowChoice(id: 2, title: "Tango d'avril", detail: "Orchestre Pastis"), ShowChoice(id: 3, title: "Citron électrique", detail: "Nina Volt")]
        r.blind?.correct = 1; r.blind?.answer = "Le Phare de minuit"; r.blind?.song = QuizSong(id: 1, title: "Le Phare de minuit", artist: "Les Lampions", palette: ["#E4572E", "#F3A712"])
        r.blind?.gained = ["p1": 1100, "p3": 700]; r.blind?.streaks = ["p1": 2]
        try render("show-12-reveal", r)
        var sing = r
        sing.phase = .singNext; sing.timerEndsAt = .now.addingTimeInterval(7); sing.blind?.singer = "p1"; sing.blind?.line = "Le vent du large a pris nos voix"; sing.blind?.words = ["on", "danse", "encore"]
        try render("show-13-sing", sing)
        var board = state(.evening, .solo, .scoreboard, timer: 9)
        let segs: [ShowSegment] = [.init(id: "s1", kind: .blind, done: true), .init(id: "s2", kind: .relay, done: true), .init(id: "s3", kind: .solo, teamID: "t2"), .init(id: "s4", kind: .ensemble), .init(id: "s5", kind: .solo, teamID: "t1"), .init(id: "s6", kind: .battle, finale: true)]
        board.evening = ShowEveningState(segments: segs, index: 2, board: ShowTeams.rank([("t1", "Les Lampions", "#FFB547", 16), ("t2", "Les Cigales", "#7BE07B", 20)]), gained: ["t2": 10, "t1": 6])
        try render("show-14-programme", board)
        var end = board
        end.phase = .ceremony; end.phaseStartedAt = .now.addingTimeInterval(-7)
        end.evening?.trophies = [ShowTrophy(kind: "singer", name: "Hugo", colorHex: "#7BE07B", value: 87), ShowTrophy(kind: "chain", name: "", colorHex: "#FFC145", value: 9), ShowTrophy(kind: "fastest", name: "Inès", colorHex: "#FFC145", value: 1240)]
        try render("show-15-ceremony", end)
        try render("show-16-podium", state(.battle, .battle, .gameOver, age: 6, teams: false))
        end.phase = .gameOver
        try render("show-17-evening-over", end)
        try render("show-18-mode-picker", nil) { $0.mode = nil }
    }
}
