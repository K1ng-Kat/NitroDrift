import Foundation

/// Authored on the same junctions as Route Lab. Codes are kept stable
/// because round order and stored results belong to a particular cup.
struct GPStage {
    let title: String
    let course: CustomCourse

    init(_ title: String, _ code: String) {
        self.title = title
        self.course = CustomCourse(code: code)!
    }
}

enum GPCup: Int, CaseIterable, Codable {
    case neon, harbor, crown
    var title: String { ["Neon Cup", "Harbor Cup", "Crown Cup"][rawValue] }
    var emblem: String { ["bolt.fill", "ferry.fill", "crown.fill"][rawValue] }
    var bonus: Int { [1500, 2500, 4000][rawValue] }
    var stages: [GPStage] { Self.races[rawValue] }

    private static let races = [
        [
            GPStage("Launch Strip", "ND1-D3D2D1"),
            GPStage("West End Run", "ND1-D2B2B5E5"),
            GPStage("Neon Ring", "ND2-D3F3F5D5D4")
        ],
        [
            GPStage("Crosswind", "ND1-D2G2G6E6E4B4"),
            GPStage("Freight Line", "ND1-D3C3C6G6G1D1"),
            GPStage("Pier Sprint", "ND1-D1F1F7B7B5E5"),
            GPStage("Breakwater", "ND2-D2F2F6C6C4D4")
        ],
        [
            GPStage("After Hours", "ND1-D1A1A5F5F3G3G6"),
            GPStage("Skyline East", "ND3-D2F2F5D5D4"),
            GPStage("Lantern Loop", "ND2-D3B3B1A1A5C5C4D4"),
            GPStage("Outer Limits", "ND1-D1G1G7A7A2C2C4D4"),
            GPStage("Victory Lane", "ND2-D1F1F5B5B4D4")
        ]
    ]
}

enum GPClass: Int, CaseIterable, Codable {
    case club, pro, elite
    var title: String { ["Club", "Pro", "Elite"][rawValue] }
    func scale(_ amount: Int) -> Int { amount * (4 + rawValue) / 4 }
}

struct GPEntry: Equatable {
    let cup: GPCup
    let tier: GPClass
    var key: String { "\(cup.rawValue)-\(tier.rawValue)" }
    var purse: Int { tier.scale(cup.bonus) }
}

enum GPGrid {
    static let names = ["You", "Vega", "Mako", "Sol"]
    static let points = [10, 6, 4, 2]

    static func order(_ times: [Double]) -> [Int] {
        times.indices.sorted { times[$0] == times[$1] ? $0 < $1 : times[$0] < times[$1] }
    }
    static func place(_ rank: Int) -> String { ["1st", "2nd", "3rd", "4th"][rank - 1] }
}

/// The player's position in the four-element arrays is always zero.
/// Rankings use points, then elapsed time across all rounds.
struct GPTable: Codable {
    private(set) var rounds: [[Double]] = []

    var scores: [Int] {
        var values = [0, 0, 0, 0]
        for times in rounds {
            for (place, id) in GPGrid.order(times).enumerated() { values[id] += GPGrid.points[place] }
        }
        return values
    }

    var order: [Int] {
        let points = scores
        var total = [0.0, 0.0, 0.0, 0.0]
        for times in rounds {
            for i in times.indices { total[i] += times[i] }
        }
        return points.indices.sorted { a, b in
            if points[a] != points[b] { return points[a] > points[b] }
            return total[a] == total[b] ? a < b : total[a] < total[b]
        }
    }

    static func valid(_ times: [Double]) -> Bool {
        times.count == 4 && times.allSatisfy { $0.isFinite && $0 > 0 && $0 < 3600 }
    }
    mutating func append(_ times: [Double]) {
        guard Self.valid(times) else { return }
        rounds.append(times)
    }
}

struct GPBook {
    private struct Records: Codable {
        var tables = [String: GPTable]()
        var medals = [String: Int]()
        var lastCup = GPCup.neon
        var lastClass = GPClass.club
    }

    private static let key = "grandprix.v1"
    private let store: UserDefaults
    private var records: Records
    var selection: GPEntry { GPEntry(cup: records.lastCup, tier: records.lastClass) }

    init(store: UserDefaults = .standard) {
        self.store = store
        let data = store.data(forKey: Self.key) ?? Data()
        records = (try? JSONDecoder().decode(Records.self, from: data)) ?? Records()
        records.medals = records.medals.filter { (1...4).contains($0.value) }
        for cup in GPCup.allCases {
            for tier in GPClass.allCases {
                let key = GPEntry(cup: cup, tier: tier).key
                guard let table = records.tables[key] else { continue }
                if table.rounds.count > cup.stages.count || !table.rounds.allSatisfy(GPTable.valid) {
                    records.tables[key] = nil
                }
            }
        }
    }

    func table(_ entry: GPEntry) -> GPTable { records.tables[entry.key] ?? GPTable() }
    func best(_ entry: GPEntry) -> Int? { records.medals[entry.key] }
    func gold(_ cup: GPCup) -> Bool {
        GPClass.allCases.contains { best(GPEntry(cup: cup, tier: $0)) == 1 }
    }
    var trophies: Int { records.medals.values.filter { $0 == 1 }.count }

    private func save() {
        if let data = try? JSONEncoder().encode(records) { store.set(data, forKey: Self.key) }
    }
    mutating func choose(_ entry: GPEntry) {
        guard selection != entry else { return }
        records.lastCup = entry.cup
        records.lastClass = entry.tier
        save()
    }
    mutating func restart(_ entry: GPEntry) {
        records.tables[entry.key] = nil
        save()
    }

    // A single save advances the round and commits its finishing order.
    // Returning from pause or double-tapping can't append the same race.
    mutating func record(_ entry: GPEntry, round: Int, times: [Double]) -> GPTable? {
        var board = table(entry)
        guard round == board.rounds.count, round < entry.cup.stages.count, GPTable.valid(times) else { return nil }
        board.append(times)
        records.tables[entry.key] = board
        if board.rounds.count == entry.cup.stages.count {
            let rank = board.order.firstIndex(of: 0)! + 1
            records.medals[entry.key] = min(rank, best(entry) ?? 4)
        }
        save()
        return board
    }
}
