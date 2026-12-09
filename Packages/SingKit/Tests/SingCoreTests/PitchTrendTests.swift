import Testing
@testable import SingCore

struct SingerColorTests {
    @Test func everyoneGetsAColorOfTheirOwnNeverPinkOrBlue() {
        let colors = SingerColors.assign(["#FF8A3D", "#FF5E3A", "#3D7BFF", "#FF4FA3", nil, nil])
        #expect(colors[0] == "#FF8A3D")
        #expect(Set(colors).count == colors.count)
        for c in colors { #expect(!SingerColors.isPinkOrBlue(c)) }
        for i in colors.indices { for j in colors.indices where j > i { #expect(SingerColors.distance(colors[i], colors[j]) >= 20) } }
    }

    @Test func profileColorKeptWhenFree() {
        #expect(SingerColors.assign(["#7BE07B", "#B28DFF"]) == ["#7BE07B", "#B28DFF"])
    }
}

struct PitchTrendTests {
    @Test func syllablesMergeIntoAFewTrendBars() {
        let midis: [Float] = [60, 61, 60, 62, 67, 68, 67, 66]
        let notes = midis.enumerated().map { i, m in PitchNote(start: Double(i) * 0.3, end: Double(i) * 0.3 + 0.25, midi: m) }
        let t = PitchTrack(notes: notes).trend()
        #expect(t.notes.count >= 2 && t.notes.count <= 4)
        #expect(t.notes.first?.start == 0)
    }

    @Test func trackerSlipIsPulledBack() {
        let midis: [Float] = [60, 61, 60, 84, 61, 60, 62]
        let notes = midis.enumerated().map { i, m in PitchNote(start: Double(i) * 0.3, end: Double(i) * 0.3 + 0.25, midi: m) }
        let t = PitchTrack(notes: notes).trend()
        for n in t.notes { #expect(n.midi < 66 && n.finalMidi < 66) }
    }
}
