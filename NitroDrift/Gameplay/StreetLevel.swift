import Foundation

/// Unlock the next driving challenge on a win. Replays retain the best time.
struct StreetLevel: Identifiable {
    enum Goal: Equatable {
        case distance, speed, drift, boost, fast
        case combo([Requirement])
    }

    /// Combo goals can be completed in any order in a single attempt.
    /// Speed is the peak for the run, so braking into a drift keeps it.
    struct Requirement: Equatable {
        let metric: Career.Metric
        let amount: Int

        init(_ metric: Career.Metric, _ amount: Int) {
            self.metric = metric
            self.amount = amount
        }

        var unit: String {
            switch metric {
            case .meters: return "m"
            case .speed: return "km/h"
            case .drift: return "drift"
            case .boost: return "m nitro"
            case .fast: return "m at 120+ km/h"
            default: return metric.rawValue
            }
        }

        func value(_ run: Career.Stats, drift: Int) -> Int {
            // The active drift score lives in GameSession, not the lifetime ledger.
            metric == .drift ? drift : metric.value(in: run)
        }
    }
    let id: Int
    let title: String
    let goal: Goal
    let target: Int
    let seconds: Int
    let reward: Int

    private static func combo(_ id: Int, _ title: String, _ goals: [Requirement],
                              seconds: Int, reward: Int) -> StreetLevel {
        StreetLevel(id: id, title: title, goal: .combo(goals), target: goals.count, seconds: seconds, reward: reward)
    }

    static let all = [
        StreetLevel(id: 1, title: "First Run", goal: .distance, target: 400, seconds: 35, reward: 500),
        StreetLevel(id: 2, title: "Open Throttle", goal: .speed, target: 120, seconds: 25, reward: 650),
        StreetLevel(id: 3, title: "Sideways", goal: .drift, target: 80, seconds: 50, reward: 800),
        StreetLevel(id: 4, title: "Endurance", goal: .distance, target: 1500, seconds: 65, reward: 1000),
        StreetLevel(id: 5, title: "Redline", goal: .speed, target: 175, seconds: 24, reward: 1200),
        StreetLevel(id: 6, title: "Drift King", goal: .drift, target: 300, seconds: 70, reward: 1600),
        StreetLevel(id: 7, title: "Ignition", goal: .boost, target: 130, seconds: 35, reward: 1200),
        StreetLevel(id: 8, title: "Express Lane", goal: .fast, target: 600, seconds: 45, reward: 1300),
        StreetLevel(id: 9, title: "Overdrive", goal: .speed, target: 180, seconds: 28, reward: 1450),
        StreetLevel(id: 10, title: "Second Wind", goal: .distance, target: 2100, seconds: 85, reward: 1650),
        StreetLevel(id: 11, title: "Countersteer", goal: .drift, target: 390, seconds: 80, reward: 1800),
        StreetLevel(id: 12, title: "Pressure Drop", goal: .boost, target: 350, seconds: 55, reward: 2000),
        StreetLevel(id: 13, title: "Velocity", goal: .fast, target: 1200, seconds: 62, reward: 2200),
        StreetLevel(id: 14, title: "Afterburner", goal: .boost, target: 500, seconds: 70, reward: 2300),
        StreetLevel(id: 15, title: "Limit Break", goal: .speed, target: 200, seconds: 40, reward: 2400),
        StreetLevel(id: 16, title: "Rubber Burner", goal: .drift, target: 500, seconds: 100, reward: 2500),
        StreetLevel(id: 17, title: "High Stakes", goal: .fast, target: 1800, seconds: 90, reward: 2750),
        StreetLevel(id: 18, title: "Grand Finale", goal: .distance, target: 3200, seconds: 115, reward: 3500),

        combo(19, "Breakaway", [.init(.speed, 160), .init(.drift, 180)], seconds: 70, reward: 2800),
        combo(20, "Long Burn", [.init(.boost, 350), .init(.meters, 2000)], seconds: 100, reward: 3000),
        combo(21, "Switchback", [.init(.drift, 300), .init(.fast, 700)], seconds: 100, reward: 3250),
        combo(22, "Launch Code", [.init(.speed, 190), .init(.boost, 420)], seconds: 80, reward: 3500),
        combo(23, "Broadside", [.init(.drift, 400), .init(.meters, 2100)], seconds: 118, reward: 3750),
        combo(24, "Triple Threat", [.init(.speed, 170), .init(.boost, 280), .init(.drift, 280)],
              seconds: 110, reward: 4250),

        combo(25, "Runaway", [.init(.speed, 180), .init(.boost, 400), .init(.meters, 2600)],
              seconds: 120, reward: 4000),
        combo(26, "Fishtail", [.init(.drift, 300), .init(.fast, 1500)], seconds: 115, reward: 4250),
        combo(27, "Hot Streak", [.init(.speed, 190), .init(.fast, 2400)], seconds: 125, reward: 4500),
        combo(28, "Firewall", [.init(.boost, 550), .init(.drift, 400)], seconds: 135, reward: 4750),
        combo(29, "Red Shift", [.init(.speed, 200), .init(.drift, 375), .init(.meters, 3000)],
              seconds: 140, reward: 5000),
        combo(30, "City Legend", [.init(.boost, 500), .init(.drift, 500), .init(.meters, 4000)],
              seconds: 175, reward: 6500)
    ]

    static let chapters = ["Rookie", "Pro", "Elite", "Master", "Legend"]
    static let perChapter = 6

    var combined: Bool {
        if case .combo = goal { return true }
        return false
    }

    var objective: String {
        switch goal {
        case .distance: return "Drive \(target) m"
        case .speed: return "Reach \(target) km/h"
        case .drift: return "Score \(target) drift points"
        case .boost: return "Nitro for \(target) m"
        case .fast: return "\(target) m at 120+ km/h"
        case .combo(let goals):
            return goals.map { "\($0.amount) \($0.unit)" }.joined(separator: " + ")
        }
    }

    func progress(meters: Double, speed: Int, drift: Int, run: Career.Stats = Career.shared.run) -> Int {
        switch goal {
        case .distance: return Int(meters)
        case .speed: return speed
        case .drift: return drift
        case .boost: return Int(run.nitroMeters)
        case .fast: return Int(run.fastMeters)
        case .combo(let goals):
            var done = 0
            for goal in goals where goal.value(run, drift: drift) >= goal.amount { done += 1 }
            return done
        }
    }

    /// The counter reflects all completed requirements. Show the first
    /// remaining target alongside it to keep the compact racing HUD legible.
    func liveScore(_ value: Int, drift: Int, run: Career.Stats = Career.shared.run) -> String {
        guard case .combo(let goals) = goal,
              let next = goals.first(where: { $0.value(run, drift: drift) < $0.amount })
        else { return score(value) }
        let unit = next.metric == .fast ? "M 120+" : next.unit.uppercased()
        return "\(value)/\(target) • \(next.value(run, drift: drift))/\(next.amount) \(unit)"
    }

    func score(_ value: Int) -> String {
        let unit: String
        switch goal {
        case .distance: unit = "M"
        case .speed: unit = "KM/H"
        case .drift: unit = "DRIFT"
        case .boost: unit = "NITRO M"
        case .fast: unit = "M 120+"
        case .combo: unit = "GOALS"
        }
        return "\(min(value, target))/\(target) \(unit)"
    }
}

// Existing saves already hold exact best times. Derive medals without
// rewriting progression or changing any level's original win condition.
extension StreetLevel {
    private static let goldTimes = [
        16, 9, 15, 46, 17, 40,
        24, 32, 18, 65, 50, 46,
        46, 65, 38, 68, 68, 94,
        42, 67, 70, 50, 99, 67,
        82, 103, 94, 97, 117, 145
    ]
    var goldTime: Int { Self.goldTimes[id - 1] }
    var silverTime: Int { (seconds + goldTime) / 2 }
    func stars(_ time: Double?) -> Int {
        guard let time else { return 0 }
        if time <= Double(goldTime) { return 3 }
        return time <= Double(silverTime) ? 2 : 1
    }
    func nextTarget(_ time: Double?) -> (stars: Int, seconds: Int) {
        switch stars(time) {
        case 0: return (1, seconds)
        case 1: return (2, silverTime)
        default: return (3, goldTime)
        }
    }
}
