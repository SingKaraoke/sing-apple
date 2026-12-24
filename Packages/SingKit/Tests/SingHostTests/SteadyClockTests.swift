import Testing
@testable import SingHost

struct SteadyClockTests {
    @Test func evensOutStepsWithoutFallingBehind() {
        var clock = SteadyClock()
        var last = 0.0, uneven = 0.0
        for i in 0..<1200 {
            let now = Double(i) / 60
            let raw = (now / 0.05).rounded(.down) * 0.05
            let v = clock.follow(raw, rate: 1, now: now)
            if i > 120 {
                uneven = max(uneven, abs(v - last - 1.0 / 60))
                #expect(abs(v - (now - 0.025)) < 0.02)
            }
            last = v
        }
        #expect(uneven < 0.003)
    }

    @Test func takesARealJumpAtOnce() {
        var clock = SteadyClock()
        _ = clock.follow(10, rate: 1, now: 0)
        #expect(clock.follow(95, rate: 1, now: 0.016) == 95)
    }
}
