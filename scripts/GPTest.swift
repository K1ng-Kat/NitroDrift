import Foundation

@main
struct GPTest {
    static func scoring() {
        precondition(GPGrid.names.count == 4 && GPGrid.points == [10, 6, 4, 2])
        precondition(GPGrid.order([80, 80, 80, 80]) == [0, 1, 2, 3])
        var board = GPTable()
        for invalid: [Double] in [[], [3, 2, 1], [100, 90, 80, 70, 60], [1, 2, 3, .nan],
                                  [1, .infinity, 2, 3], [0, 1, 2, 3], [-4, 3, 2, 1], [3600, 1, 2, 3]] {
            board.append(invalid)
            precondition(board.rounds.isEmpty)
        }
        board.append([80, 90, 100, 110])
        precondition(board.scores == [10, 6, 4, 2])
        board.append([101, 80, 110, 108])
        precondition(board.scores == [16, 16, 6, 6])
        precondition(board.order == [1, 0, 2, 3], "Combined time must break ties")
    }

    static func field(_ stage: GPStage, tier: GPClass, round: Int, wet: Bool) -> [Double] {
        let route = stage.course
        precondition(route.ready && CustomCourse(code: route.code) == route)
        var times = [Double]()
        for index in 0..<3 {
            var bot = CupDriver(course: route, index: index, difficulty: tier.rawValue, wet: wet, round: round)
            let splits = (0..<route.count).map { bot.split($0) }
            precondition(splits.last == bot.finishTime && zip(splits, splits.dropFirst()).allSatisfy { $0 < $1 })
            precondition(bot.finishTime > 0 && bot.finishTime < Double(route.seconds))
            // A half-second seek still has to count every gate and lap in order.
            var prior = bot.progress
            for step in 0...Int(ceil(2 * bot.finishTime)) {
                bot.update(elapsed: Double(step) / 2)
                precondition(bot.progress >= prior - 1e-8)
                prior = bot.progress
            }
            precondition(bot.finished && bot.passed == route.count)
            let goal = CustomCourse.point(route.gates.last!)
            precondition(hypot(bot.x - goal.x, bot.z - goal.z) < 15)
            times.append(bot.finishTime)
        }
        return times
    }

    static func main() {
        scoring()
        let suite = "Test.GrandPrix.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        var book = GPBook(store: store)
        precondition(book.trophies == 0)
        let debut = GPEntry(cup: .neon, tier: .club)
        let loss: [Double] = [110, 90, 80, 100]
        for i in debut.cup.stages.indices {
            precondition(book.record(debut, round: i, times: loss) != nil)
        }
        precondition(GPBook(store: store).best(debut) == 4 && book.trophies == 0)
        book.restart(debut)
        precondition(book.best(debut) == 4 && book.table(debut).rounds.isEmpty)

        var trophies = 0
        var routes = Set<String>()
        for cup in GPCup.allCases {
            for stage in cup.stages { precondition(routes.insert(stage.course.code).inserted) }
            var purse = 0
            for tier in GPClass.allCases {
                let entry = GPEntry(cup: cup, tier: tier)
                book.choose(entry)
                precondition(entry.purse > purse)
                purse = entry.purse
                precondition(book.record(entry, round: 1, times: loss) == nil)
                precondition(book.record(entry, round: 0, times: [1, 2, 3]) == nil)
                for (round, stage) in cup.stages.enumerated() {
                    let dry = field(stage, tier: tier, round: round, wet: false)
                    let wet = field(stage, tier: tier, round: round, wet: true)
                    for i in dry.indices { precondition(dry[i] < wet[i]) }
                    let ai = round.isMultiple(of: 2) ? dry : wet
                    let times = [ai.min()! * 0.95] + ai
                    guard let board = book.record(entry, round: round, times: times)
                    else { preconditionFailure("Failed to record a valid result") }
                    precondition(board.scores[0] == (round + 1) * 10)
                    precondition(board.scores.reduce(0, +) == (round + 1) * 22)
                    precondition(board.order.first == 0)
                    precondition(book.record(entry, round: round, times: times) == nil)
                    book = GPBook(store: store)
                    precondition(book.selection == entry && book.table(entry).rounds == board.rounds)
                    precondition(book.record(entry, round: round, times: loss) == nil)
                    if round + 1 < cup.stages.count { precondition(book.trophies == trophies) }
                }
                trophies += 1
                precondition(book.gold(cup) && book.best(entry) == 1 && book.trophies == trophies)
                precondition(book.record(entry, round: cup.stages.count, times: loss) == nil)
            }
        }
        precondition(routes.count == 12 && trophies == 9)
        book.restart(debut)
        for i in debut.cup.stages.indices {
            precondition(book.record(debut, round: i, times: loss) != nil)
        }
        book = GPBook(store: store)
        precondition(book.trophies == trophies && book.best(debut) == 1)
        for cup in GPCup.allCases {
            for tier in GPClass.allCases {
                let entry = GPEntry(cup: cup, tier: tier)
                precondition(book.table(entry).rounds.count == cup.stages.count)
            }
        }
        print("PASS: all Grand Prix routes, three classes, wet and dry fields, standings, saves, duplicates and trophies")
    }
}
