import Foundation

/// Unlock the next driving challenge on a win. Replays retain the best time.
struct StreetLevel: Identifiable {
    enum Goal { case distance, speed, drift, boost, fast }
    let id: Int
    let title: String
    let goal: Goal
    let target: Int
    let seconds: Int
    let reward: Int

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
        StreetLevel(id: 18, title: "Grand Finale", goal: .distance, target: 3200, seconds: 115, reward: 3500)
    ]

    static let chapters = ["Rookie", "Pro", "Elite"]
    static let perChapter = 6

    var objective: String {
        switch goal {
        case .distance: return "Drive \(target) m"
        case .speed: return "Reach \(target) km/h"
        case .drift: return "Score \(target) drift points"
        case .boost: return "Nitro for \(target) m"
        case .fast: return "\(target) m at 120+ km/h"
        }
    }

    func progress(meters: Double, speed: Int, drift: Int) -> Int {
        switch goal {
        case .distance: return Int(meters)
        case .speed: return speed
        case .drift: return drift
        case .boost: return Int(Career.shared.run.nitroMeters)
        case .fast: return Int(Career.shared.run.fastMeters)
        }
    }

    func score(_ value: Int) -> String {
        let unit: String
        switch goal {
        case .distance: unit = "M"
        case .speed: unit = "KM/H"
        case .drift: unit = "DRIFT"
        case .boost: unit = "NITRO M"
        case .fast: unit = "M 120+"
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
        46, 65, 38, 68, 68, 94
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
