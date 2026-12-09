import Foundation
import Testing
@testable import SingCore

@Suite struct LivePitchFrameTests {
    func pts(_ times: [Double]) -> [LivePitchPoint] { times.map { LivePitchPoint(time: $0, midi: 60, onTarget: true) } }

    @Test func frameKeepsOnlyTheLastTenths() {
        let f = LivePitchFrame.frame(points: pts([1, 1.5, 1.8, 2.0]), score: 70, voices: [])
        #expect(f.points.map { $0[0] } == [1.8, 2.0])
        #expect(f.score == 70)
    }

    @Test func roundTripsThroughTheProtocol() throws {
        let v = LiveVoice(id: "phone-a", name: "Ana", emoji: "🎤", colorHex: "#3DDBB0", points: pts([3, 3.1]), score: 55)
        let msg = ServerMessage.livePitch(LivePitchFrame.frame(points: pts([3.1]), score: 60, voices: [v]))
        let data = try SingProtocol.encoder().encode(msg)
        guard case .livePitch(let back) = try SingProtocol.decoder().decode(ServerMessage.self, from: data) else { Issue.record("wrong type"); return }
        #expect(back.voices.first?.colorHex == "#3DDBB0")
        #expect(LivePitchFrame.unpack(back.voices[0].points).count == 2)
    }

    @Test func bufferMergesOverlappingFramesWithoutDuplicates() {
        var b = LivePitchBuffer()
        b.apply(LivePitchFrame(points: LivePitchFrame.pack(pts([1.0, 1.1, 1.2])), score: 10))
        b.apply(LivePitchFrame(points: LivePitchFrame.pack(pts([1.1, 1.2, 1.3])), score: 20))
        #expect(b.points.map(\.time) == [1.0, 1.1, 1.2, 1.3])
        #expect(b.score == 20)
    }

    @Test func bufferStartsOverWhenTimeGoesBack() {
        var b = LivePitchBuffer()
        b.apply(LivePitchFrame(points: LivePitchFrame.pack(pts([50, 50.1])), score: nil))
        b.apply(LivePitchFrame(points: LivePitchFrame.pack(pts([0.2])), score: nil))
        #expect(b.points.map(\.time) == [0.2])
    }

    @Test func bufferKeepsEachVoiceApart() {
        var b = LivePitchBuffer()
        let a = LivePitchFrame.Voice(id: "a", name: "A", colorHex: "#FFAA00", points: LivePitchFrame.pack(pts([1])))
        let c = LivePitchFrame.Voice(id: "c", name: "C", colorHex: "#3DDBB0", points: LivePitchFrame.pack(pts([1])))
        b.apply(LivePitchFrame(points: [], score: nil, voices: [a, c]))
        var a2 = a; a2.points = LivePitchFrame.pack(pts([1.1]))
        b.apply(LivePitchFrame(points: [], score: nil, voices: [a2, c]))
        #expect(b.voices.map(\.id) == ["a", "c"])
        #expect(b.voices[0].points.map(\.time) == [1, 1.1])
        #expect(b.voices[1].points.map(\.time) == [1])
    }
}

@Suite struct SystemSettingsCodingTests {
    @Test func maintenanceOffSurvivesARoundTrip() throws {
        var s = SystemSettings()
        s.maintenanceHour = nil
        let back = try JSONDecoder().decode(SystemSettings.self, from: JSONEncoder().encode(s))
        #expect(back.maintenanceHour == nil)
        #expect(try JSONDecoder().decode(SystemSettings.self, from: Data("{}".utf8)).maintenanceHour == 4)
    }
}
