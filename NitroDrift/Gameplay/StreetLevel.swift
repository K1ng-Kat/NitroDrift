import Foundation

/// Unlock the next driving challenge on a win. Replays retain the best time.
struct StreetLevel: Identifiable {
    enum Goal { case distance, speed, drift }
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
        StreetLevel(id: 6, title: "Drift King", goal: .drift, target: 300, seconds: 70, reward: 1600)
    ]

    var objective: String {
        switch goal {
        case .distance: return "Drive \(target) m"
        case .speed: return "Reach \(target) km/h"
        case .drift: return "Score \(target) drift points"
        }
    }

    func progress(meters: Double, speed: Int, drift: Int) -> Int {
        switch goal {
        case .distance: return Int(meters)
        case .speed: return speed
        case .drift: return drift
        }
    }

    func score(_ value: Int) -> String {
        let unit = goal == .distance ? "M" : goal == .speed ? "KM/H" : "DRIFT"
        return "\(min(value, target))/\(target) \(unit)"
    }
}
