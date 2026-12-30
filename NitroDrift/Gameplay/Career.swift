import Foundation

/// A single local save. All mutations happen on the game thread. No publishing,
/// encoding or date formatting on a normal frame.
final class Career {
    static let shared = Career()

    struct Stats: Codable {
        var meters = 0.0
        var topSpeed = 0
        var nitroMeters = 0.0
        var fastMeters = 0.0
        var nightMeters = 0.0
        var rainMeters = 0.0
        var movingSeconds = 0.0
        var drift = 0
        var wins = 0

        mutating func add(dt: Double, distance: Double, speed: Int, boosting: Bool, rain: Bool, night: Bool) {
            meters += distance
            topSpeed = max(topSpeed, speed)
            if boosting { nitroMeters += distance }
            if speed >= 120 { fastMeters += distance }
            if rain { rainMeters += distance }
            if night { nightMeters += distance }
            movingSeconds += dt
        }
    }

    enum Metric: String {
        case meters, speed, boost, fast, night, rain, drift, wins

        var icon: String {
            switch self {
            case .meters: return "road.lanes"
            case .speed: return "speedometer"
            case .boost: return "bolt.fill"
            case .fast: return "forward.fill"
            case .night: return "moon.stars.fill"
            case .rain: return "cloud.rain.fill"
            case .drift: return "car.rear.and.tire.marks"
            case .wins: return "flag.checkered"
            }
        }

        func value(in stats: Stats) -> Int {
            switch self {
            case .meters: return Int(stats.meters)
            case .speed: return stats.topSpeed
            case .boost: return Int(stats.nitroMeters)
            case .fast: return Int(stats.fastMeters)
            case .night: return Int(stats.nightMeters)
            case .rain: return Int(stats.rainMeters)
            case .drift: return stats.drift
            case .wins: return stats.wins
            }
        }

        func objective(_ amount: Int) -> String {
            let number = amount.formatted()
            switch self {
            case .meters: return "Drive \(number) m"
            case .speed: return "Hit \(number) km/h"
            case .boost: return "Drive \(number) m on nitro"
            case .fast: return "Drive \(number) m at 120+ km/h"
            case .night: return "Drive \(number) m at night"
            case .rain: return "Drive \(number) m in rain"
            case .drift: return "Earn \(number) drift points"
            case .wins: return amount == 1 ? "Win an event" : "Win \(number) events"
            }
        }
    }

    enum Period: String, CaseIterable, Identifiable {
        case day = "Daily", week = "Weekly", lifetime = "Badges"
        var id: String { rawValue }
    }

    struct Challenge: Identifiable {
        let id: String
        let title: String
        let metric: Metric
        let target: Int
        let amount: Int
        let reward: Int
        let claimed: Bool
        var progress: Double { min(Double(amount) / Double(target), 1) }
        var ready: Bool { amount >= target && !claimed }
    }

    private struct History: Codable {
        var day = 0
        var week = 0
        var today = Stats()
        var weekly = Stats()
        var lifetime = Stats()
        var streak = 0
        var longestStreak = 0
        var claimed = Set<String>()
    }

    private let store: UserDefaults
    private let saveKey = "career.history.v1"
    private let clock: () -> Date
    private var history: History
    private var needsSave = false
    private var elapsed = 0.0
    private var clockCheck = 0.0
    private var nextDay = Date.distantPast
    private(set) var run = Stats()

    var lifetime: Stats { history.lifetime }
    var streak: Int { history.streak }
    var longestStreak: Int { history.longestStreak }
    var todayMeters: Int { Int(history.today.meters) }
    static let streakGoal = 500

    init(store: UserDefaults = .standard, clock: @escaping () -> Date = Date.init) {
        self.store = store
        self.clock = clock
        if let data = store.data(forKey: saveKey), let saved = try? JSONDecoder().decode(History.self, from: data) {
            history = saved
        } else {
            history = History()
            history.lifetime.wins = store.integer(forKey: "wins")
        }
        refresh()
    }

    /// 1 Jan 2001 was a Monday. Derive the local day number from calendar
    /// components to keep the week stable across daylight saving transitions.
    func refresh() {
        let now = clock()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let start = calendar.startOfDay(for: now)
        let anchor = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1))!
        let day = calendar.dateComponents([.day], from: anchor, to: start).day!
        nextDay = calendar.date(byAdding: .day, value: 1, to: start)!
        guard day > history.day else { return }
        if day != history.day + 1 || todayMeters < Self.streakGoal {
            history.streak = 0
        }
        history.today = Stats()
        history.day = day
        if history.week != day / 7 {
            history.week = day / 7
            history.weekly = Stats()
        }
        let weeklyPrefix = "w\(history.week)."
        history.claimed = history.claimed.filter { $0.hasPrefix("badge.") || $0.hasPrefix(weeklyPrefix) }
        needsSave = true
    }

    func startRun() {
        refresh()
        run = Stats()
    }

    func observe(dt: Double, velocity: Double, boosting: Bool, rain: Bool, night: Bool) {
        guard dt > 0, velocity > 0 else { return }
        clockCheck -= dt
        if clockCheck <= 0 {
            clockCheck = 1
            if clock() >= nextDay { refresh() }
        }
        let meters = velocity * dt
        let speed = Int((velocity * 3.6).rounded())
        let crossedToday = todayMeters < Self.streakGoal
        run.add(dt: dt, distance: meters, speed: speed, boosting: boosting, rain: rain, night: night)
        history.today.add(dt: dt, distance: meters, speed: speed, boosting: boosting, rain: rain, night: night)
        history.weekly.add(dt: dt, distance: meters, speed: speed, boosting: boosting, rain: rain, night: night)
        history.lifetime.add(dt: dt, distance: meters, speed: speed, boosting: boosting, rain: rain, night: night)
        needsSave = true
        elapsed += dt
        if crossedToday && todayMeters >= Self.streakGoal {
            history.streak += 1
            history.longestStreak = max(history.longestStreak, history.streak)
            flush()
        } else if elapsed >= 10 {
            flush()
        }
    }

    func drift(_ points: Int) {
        guard points > 0 else { return }
        if clock() >= nextDay { refresh() }
        history.today.drift += points
        history.weekly.drift += points
        history.lifetime.drift += points
        needsSave = true
    }

    func win() {
        refresh()
        history.today.wins += 1
        history.weekly.wins += 1
        history.lifetime.wins += 1
        needsSave = true
        flush()
    }

    func flush() {
        guard needsSave, let data = try? JSONEncoder().encode(history) else { return }
        store.set(data, forKey: saveKey)
        needsSave = false
        elapsed = 0
    }

    /// Every goal uses an immutable key. A stale or double tap cannot redeem
    /// an earlier day's reward, or collect the same credits twice.
    private func mission(_ key: String, _ title: String, _ metric: Metric, _ target: Int,
                         _ reward: Int, _ stats: Stats) -> Challenge {
        let id = "\(key).\(metric.rawValue).\(target)"
        return Challenge(id: id, title: title, metric: metric, target: target,
                         amount: metric.value(in: stats), reward: reward, claimed: history.claimed.contains(id))
    }

    var streakBonus: Challenge {
        let upcoming = todayMeters < Self.streakGoal ? streak + 1 : streak
        return mission("s\(history.day)", "Daily streak", .meters, Self.streakGoal,
                       100 + min(6, max(0, upcoming - 1)) * 50, history.today)
    }

    func challenges(_ period: Period) -> [Challenge] {
        if period == .lifetime {
            let stats = history.lifetime
            return [
                mission("badge", "Debut", .wins, 1, 250, stats),
                mission("badge", "Redline", .speed, 180, 350, stats),
                mission("badge", "Powerslide", .drift, 300, 450, stats),
                mission("badge", "Streetwise", .meters, 10_000, 650, stats),
                mission("badge", "Afterburner", .boost, 2_500, 750, stats),
                mission("badge", "After hours", .night, 15_000, 900, stats),
                mission("badge", "Storm chaser", .rain, 15_000, 900, stats),
                mission("badge", "Podium regular", .wins, 10, 1_000, stats),
                mission("badge", "Sideways", .drift, 5_000, 1_500, stats),
                mission("badge", "Express lane", .fast, 50_000, 1_750, stats),
                mission("badge", "City legend", .wins, 50, 2_500, stats),
                mission("badge", "Century club", .meters, 100_000, 3_000, stats)
            ]
        }
        let weekly = period == .week
        let index = weekly ? history.week : history.day
        let key = weekly ? "w\(index)" : "d\(index)"
        let stats = weekly ? history.weekly : history.today
        let routes: [(String, Metric, Int)] = [
            ("City tour", .meters, 2_000), ("Night shift", .night, 1_500),
            ("Rain runner", .rain, 1_000), ("Long haul", .meters, 3_000)
        ]
        let skills: [(String, Metric, Int)] = [
            ("Full boost", .boost, 200), ("Drift school", .drift, 150), ("Fast lane", .fast, 500)
        ]
        let route = routes[index % routes.count], skill = skills[index % skills.count]
        return [
            mission(key, route.0, route.1, route.2 * (weekly ? 6 : 1), weekly ? 1_250 : 250, stats),
            mission(key, skill.0, skill.1, skill.2 * (weekly ? 6 : 1), weekly ? 1_500 : 350, stats),
            index.isMultiple(of: 2)
                ? mission(key, "Winner’s circle", .wins, weekly ? 7 : 1, weekly ? 1_750 : 400, stats)
                : mission(key, "Top gear", .speed, weekly ? 195 : 150, weekly ? 1_000 : 300, stats)
        ]
    }

    private var available: [Challenge] {
        [streakBonus] + Period.allCases.flatMap { challenges($0) }
    }

    var readyCount: Int { available.filter(\.ready).count }

    @discardableResult
    func claim(_ id: String) -> Int {
        refresh()
        guard let payout = available.first(where: { $0.id == id && $0.ready }) else { return 0 }
        history.claimed.insert(id)
        needsSave = true
        flush()
        return payout.reward
    }
}
