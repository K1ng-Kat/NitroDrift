import Foundation

@main
struct SkillTest {
    static func main() {
        var pass = ClosePass()
        precondition(!pass.check(distanceSquared: 26, speed: 34, enabled: true))
        for _ in 0..<120 { precondition(!pass.check(distanceSquared: 32, speed: 34, enabled: true)) }
        precondition(pass.check(distanceSquared: 78, speed: 34, enabled: true))
        precondition(!pass.check(distanceSquared: 110, speed: 34, enabled: true))
        for d in [36.0, 22, 7, 16, 32, 75] {
            precondition(!pass.check(distanceSquared: d, speed: 40, enabled: true))
        }
        for hz in [30, 60, 120] {
            var chain = SkillChain()
            var score = 0
            let dt = 1.0 / Double(hz)
            for i in 0..<(hz * 10) {
                let t = Double(i) * dt
                score += chain.step(time: t, dt: dt, speed: t < 3.8 ? 45 : 0,
                                    sliding: t < 0.63, boosting: t < 2.1,
                                    closePass: i == 1, collision: false)
            }
            precondition(score == 175 + 115 + 75 * 2 + 90 * 2)
            precondition(chain.banner == nil)
            for i in 0..<(hz * 7) {
                let t = Double(i) * dt
                let won = chain.step(time: t, dt: dt, speed: 32, sliding: t < 1,
                                     boosting: false, closePass: i == 1, collision: i == hz)
                precondition(won == 0)
            }
            for n in 1...10 {
                let won = chain.step(time: Double(n), dt: dt, speed: 36, sliding: false,
                                     boosting: false, closePass: true, collision: false)
                precondition(won == (n == 10 ? 175 * 30 : 0))
            }
        }
        print("PASS: skill combos, near misses, collision cancellation and banking at 30, 60 and 120 Hz")
    }
}
