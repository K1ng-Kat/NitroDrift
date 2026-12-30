import Foundation

/// Track an approach until the car clears the other vehicle. Staying
/// alongside one car, reversing or touching it cannot earn extra passes.
struct ClosePass {
    private var state = 0
    mutating func check(distanceSquared d: Double, speed: Double, enabled: Bool) -> Bool {
        if !enabled || d < 3.1 * 3.1 { state = 2 }
        if d > 8 * 8 {
            defer { state = 0 }
            return state == 1 && speed >= 18 && d < 14 * 14
        }
        if state == 0 && d < 6.3 * 6.3 && speed >= 25 { state = 1 }
        return false
    }
}

/// Evaluated once after physics. No timers, retained traffic nodes or
/// storage writes while building a skill chain. Only banked scores persist.
struct SkillChain {
    struct Banner: Equatable {
        var name: String
        var score: Int
        var multiplier: Int
        var expires: Double
        var payout: Int
    }
    private(set) var banner: Banner?
    private var drift = 0.0
    private var highSpeed = 0.0
    private var boost = 0.0
    private var moves = 0
    private var score = 0
    private var until = 0.0
    static let window = 4.0

    mutating func step(time: Double, dt: Double, speed: Double, sliding: Bool, boosting: Bool,
                       closePass: Bool, collision: Bool) -> Int {
        if collision {
            let lost = moves > 0
            self = SkillChain()
            if lost { banner = Banner(name: "Chain lost", score: 0, multiplier: 0, expires: time + 1.3, payout: 0) }
            return 0
        }
        if let visible = banner, visible.expires <= time { banner = nil }
        if moves > 0 && time >= until { return bank(at: time) }

        drift = sliding && speed >= 13 ? drift + dt : 0
        boost = boosting && speed > 12 ? boost + speed * dt : 0
        highSpeed = speed >= 40 ? highSpeed + speed * dt : 0
        if highSpeed >= 160 {
            highSpeed -= 160
            add("Speed", 90, time)
        }
        if boost >= 80 {
            boost -= 80
            add("Nitro", 75, time)
        }
        if drift >= 0.55 {
            drift -= 0.55
            add("Drift", 115, time)
        }
        if closePass { add("Near miss", 175, time) }
        if moves >= 10 { return bank(at: time) }
        return 0
    }

    private mutating func add(_ name: String, _ points: Int, _ time: Double) {
        moves += 1
        let multiplier = min(5, (moves + 1) / 2)
        score += points * multiplier
        until = time + Self.window
        banner = Banner(name: name, score: score, multiplier: multiplier, expires: until, payout: 0)
    }

    private mutating func bank(at time: Double) -> Int {
        let total = score
        let pay = max(5, total / 12)
        self = SkillChain()
        banner = Banner(name: "Banked", score: total, multiplier: 0, expires: time + 2, payout: pay)
        return total
    }
}
