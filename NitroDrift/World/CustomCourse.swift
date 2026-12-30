import Foundation

/// D4 is the first junction, 35 m north of the grid. Store just the
/// junction numbers so routes can be exchanged without an account.
struct CustomCourse: Equatable, Identifiable {
    static let start = 24
    static let maxGates = 10
    static let maxLength = 5400
    private(set) var gates: [Int] = []
    private(set) var laps = 1
    var id: String { code }
    var closed: Bool { gates.last == Self.start }
    var count: Int { gates.count * laps }
    var ready: Bool { gates.count >= 2 }
    var loopMeters: Int {
        zip([Self.start] + gates, gates).reduce(0) { sum, pair in
            sum + Int(Self.point(pair.0).distance(Self.point(pair.1)))
        }
    }
    var meters: Int { 35 + loopMeters * laps }
    var maxLaps: Int { closed ? min(3, Self.maxLength / max(1, loopMeters)) : 1 }
    var seconds: Int { 14 + meters / 14 + count * 3 }
    var prize: Int { 75 + (meters / 150) * 65 + count * 30 }
    var code: String { "ND\(laps)-" + gates.map(Self.grid).joined() }
    var label: String {
        if let name = Self.featured.first(where: { $0.route == self })?.name { return name }
        let end = closed ? gates.dropLast().last : gates.last
        let first = gates.first.map(Self.grid) ?? "D4"
        return (closed ? "Loop" : "Sprint") + " · " + first + "–" + (end.map(Self.grid) ?? "D4")
    }

    static func point(_ id: Int) -> StreetPoint {
        StreetPoint(Double(id % 7 - 3) * 150, Double(id / 7 - 3) * 150)
    }

    static func grid(_ id: Int) -> String {
        String(UnicodeScalar(65 + id % 7)!) + String(id / 7 + 1)
    }

    func allows(_ id: Int) -> Bool {
        guard (0..<49).contains(id), !closed, gates.count < Self.maxGates else { return false }
        // Every driver spawns facing north. Highlight a straight launch.
        if gates.isEmpty { return id % 7 == 3 && id < Self.start }
        guard let last = gates.last, id != last, !gates.contains(id) else { return false }
        let from = Self.point(last)
        let to = Self.point(id)
        guard from.x == to.x || from.z == to.z,
              loopMeters + Int(from.distance(to)) <= Self.maxLength else { return false }
        let before = Self.point(gates.dropLast().last ?? Self.start)
        let dot = (from.x - before.x) * (to.x - from.x) + (from.z - before.z) * (to.z - from.z)
        if dot < 0 { return false }
        // A gate at D4 closes the circuit. Don't let the next lap start
        // by making a U-turn or by driving through the same gate twice.
        if id == Self.start && from.z < 0 { return false }
        return true
    }

    @discardableResult mutating func add(_ id: Int) -> Bool {
        guard allows(id) else { return false }
        gates.append(id)
        return true
    }

    mutating func undo() {
        if !gates.isEmpty { gates.removeLast() }
        laps = 1
    }

    mutating func setLaps(_ n: Int) { laps = min(max(1, n), maxLaps) }

    init() {}

    init?(code: String) {
        guard code.utf8.count <= 64 else { return nil }
        let bytes = Array(code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().utf8)
        guard (6...24).contains(bytes.count), bytes.count.isMultiple(of: 2),
              bytes[0] == 78, bytes[1] == 68, (49...51).contains(bytes[2]), bytes[3] == 45 else { return nil }
        for i in stride(from: 4, to: bytes.count, by: 2) {
            let col = Int(bytes[i]) - 65
            let row = Int(bytes[i + 1]) - 49
            guard (0...6).contains(col), (0...6).contains(row), add(row * 7 + col) else { return nil }
        }
        let number = Int(bytes[2]) - 48
        guard number <= maxLaps else { return nil }
        laps = number
    }

    static let featured: [(name: String, route: CustomCourse)] = [
        ("First Light", "ND1-D3D2D1"),
        ("Skyline Loop", "ND2-D2F2F4D4"),
        ("Dogleg", "ND1-D3B3B1F1F3G3G6"),
        ("Breakwater", "ND1-D2G2G7C7C5F5"),
        ("Cross Town", "ND2-D2B2B5F5F6D6D4"),
        ("Long Way Home", "ND1-D1A1A7G7G3E3E5D5D4")
    ].map { ($0.0, CustomCourse(code: $0.1)!) }

    static func day(_ date: Date = Date()) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar.ordinality(of: .day, in: .era, for: date) ?? 1
    }

    // Derive one of 162 closed routes from the local calendar day.
    static func daily(_ day: Int) -> Self {
        let seed = ((day % 162) * 61 + 17) % 162
        let high = seed % 3
        let low = 4 + (seed / 3) % 3
        let left = (seed / 9) % 3
        let right = 4 + (seed / 27) % 3
        let a = seed < 81 ? left : right
        let b = seed < 81 ? right : left
        var course = Self()
        for id in [high * 7 + 3, high * 7 + a, low * 7 + a, low * 7 + b, 21 + b, start] {
            course.add(id)
        }
        return course
    }
}

struct CourseTime: Codable, Equatable {
    let code: String
    let splits: [Double]
    var total: Double { splits.last ?? 0 }
}

/// Keep drafts, pins and times local. Ghost data for unpinned courses is
/// pruned along with old times so a new course every day can't grow forever.
struct CourseBook {
    static let capacity = 12
    private(set) var pins: [CustomCourse]
    private(set) var times: [CourseTime]
    private(set) var lastBonus: Int
    private let store: UserDefaults
    private static let key = "routeLab.v1."
    static func ghostKey(_ code: String) -> String { key + "ghost." + code }

    init(store: UserDefaults = .standard) {
        self.store = store
        lastBonus = store.integer(forKey: Self.key + "bonus")
        pins = (store.stringArray(forKey: Self.key + "pins") ?? []).prefix(Self.capacity)
            .compactMap { CustomCourse(code: $0) }.filter { $0.ready }
        let data = store.data(forKey: Self.key + "times") ?? Data()
        let records = (try? JSONDecoder().decode([CourseTime].self, from: data)) ?? []
        times = records.prefix(36).filter { record in
            guard let route = CustomCourse(code: record.code), route.ready,
                  record.splits.count == route.count, record.total <= Double(route.seconds) else { return false }
            return zip([0.0] + record.splits, record.splits).allSatisfy { $0.0 < $0.1 }
        }
    }

    var draft: CustomCourse? {
        get {
            guard let raw = store.string(forKey: Self.key + "draft") else { return nil }
            return raw == "ND1-" ? CustomCourse() : CustomCourse(code: raw)
        }
        nonmutating set { store.set(newValue?.code, forKey: Self.key + "draft") }
    }

    func best(_ course: CustomCourse) -> CourseTime? { times.first { $0.code == course.code } }

    mutating func pin(_ course: CustomCourse) {
        guard course.ready, !pins.contains(course), pins.count < Self.capacity else { return }
        pins.insert(course, at: 0)
        store.set(pins.map(\.code), forKey: Self.key + "pins")
    }

    mutating func remove(_ course: CustomCourse) {
        pins.removeAll { $0 == course }
        store.set(pins.map(\.code), forKey: Self.key + "pins")
    }

    @discardableResult
    mutating func finish(_ course: CustomCourse, splits: [Double], day: Int) -> Int {
        guard course.ready, splits.count == course.count, let time = splits.last,
              time <= Double(course.seconds), zip([0.0] + splits, splits).allSatisfy({ $0.0 < $0.1 }) else { return 0 }
        let code = course.code
        let prior = best(course)
        times.removeAll { $0.code == code }
        let record = CourseTime(code: code, splits: splits)
        if let prior, prior.total <= time {
            times.insert(prior, at: 0)
        } else {
            times.insert(record, at: 0)
        }
        if times.count > 36 {
            let kept = Set(pins.map(\.code) + CustomCourse.featured.map { $0.route.code })
            if let i = times.lastIndex(where: { !kept.contains($0.code) }) {
                store.removeObject(forKey: Self.ghostKey(times.remove(at: i).code))
            }
        }
        if let data = try? JSONEncoder().encode(times) { store.set(data, forKey: Self.key + "times") }
        guard day > lastBonus, course == CustomCourse.daily(day) else { return 0 }
        lastBonus = day
        store.set(day, forKey: Self.key + "bonus")
        return 1200
    }
}
