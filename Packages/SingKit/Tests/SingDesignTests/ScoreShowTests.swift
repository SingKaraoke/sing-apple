import Testing
@testable import SingDesign

/// The Android app checks the same numbers, so every screen draws the same show.
struct ScoreShowTests {
    @Test func randomMatchesAndroid() {
        let r = ShowRandom("A1B2-éntry")
        #expect(abs(r(0, 1) - 0.06361647043377161) < 1e-12)
        #expect(abs(r(149, 13) - 0.9812777610495687) < 1e-12)
        #expect(abs(ShowRandom("x")(7, 64) - 0.6889360470231622) < 1e-12)
    }

    @Test func tiers() {
        #expect(ScoreShow.tier("S") == .legend)
        #expect(ScoreShow.tier("A") == .fireworks)
        #expect(ScoreShow.tier(nil) == .bright)
        #expect(ScoreShow.tier("D") == .gentle)
        #expect(ScoreShow.countUp(87, ScoreShow.countEnd + 1) == 87)
    }
}
