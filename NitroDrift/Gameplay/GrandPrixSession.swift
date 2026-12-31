import Foundation

/// A live heat is expendable. Only a classified finish commits a cup round.
final class GPRace {
    let entry: GPEntry?
    let tier: GPClass
    let title: String
    let course: CustomCourse
    let round: Int
    var drivers = [CupDriver]()
    var lights = 3.0
    var times = [Double]()
    var board: GPTable?
    var newWrap: String?
    var order = [2, 3, 1, 0]
    var final: Bool { entry.map { round + 1 == $0.cup.stages.count } ?? false }
    var label: String {
        if let entry { return "R\(round + 1)/\(entry.cup.stages.count) · \(tier.title.uppercased())" }
        return "LAB · \(tier.title.uppercased())"
    }

    init(_ entry: GPEntry, round: Int) {
        self.entry = entry
        self.round = round
        self.tier = entry.tier
        let stage = entry.cup.stages[round]
        title = stage.title
        course = stage.course
    }

    init(_ course: CustomCourse, tier: GPClass) {
        self.course = course
        self.tier = tier
        title = course.label
        entry = nil
        round = 0
    }

    func reset(wet: Bool) {
        lights = 3
        newWrap = nil
        times = []
        board = nil
        drivers = (0..<3).map { CupDriver(course: course, index: $0, difficulty: tier.rawValue, wet: wet, round: round) }
        order = [2, 3, 1, 0]
    }

    func update(time: Double, passed: Int, x: Double, z: Double) -> Int {
        for i in drivers.indices { drivers[i].update(elapsed: time) }
        let player = CupDriver.progress(course: course, passed: passed, x: x, z: z)
        // Four cars, insertion sort. Keep the standings and buffers in place.
        func progress(_ id: Int) -> Double {
            if id == 0 { return player }
            let car = drivers[id - 1]
            return car.finished ? Double(course.count) + 1 / car.finishTime : car.progress
        }
        for i in 1..<4 {
            var j = i
            while j > 0 && progress(order[j]) > progress(order[j - 1]) {
                order.swapAt(j, j - 1)
                j -= 1
            }
        }
        return order.firstIndex(of: 0)! + 1
    }
}

extension GameSession {
    func beginCup(_ entry: GPEntry) {
        let round = cupBook.table(entry).rounds.count
        guard round < entry.cup.stages.count else { return }
        cupBook.choose(entry)
        cupRace = GPRace(entry, round: round)
        start(.cup)
    }

    func raceRivals(_ course: CustomCourse, tier: GPClass) {
        guard course.ready else { return }
        courseBook.draft = course
        cupRace = GPRace(course, tier: tier)
        start(.cup)
    }

    func leaveGrid() {
        let custom = cupRace?.entry == nil
        goToMenu()
        phase = custom ? .lab : .cup
    }

    func waitForLights(_ delta: Double) -> Bool {
        guard let race = cupRace, race.lights > -0.75 else { return false }
        race.lights -= delta
        let state = race.lights > 0 ? Int(ceil(race.lights)) : (race.lights > -0.75 ? -1 : 0)
        if state != startLights {
            startLights = state
            if state != 0 { feedback(state == -1 ? .medium : .light) }
            if state == -1 && soundEnabled { AudioDirector.shared.play(.checkpoint) }
        }
        return state > 0
    }

    func updateGrid(x: Double, z: Double) {
        guard let race = cupRace, let run = courseRace, raceResult == nil else { return }
        let place = race.update(time: raceElapsed, passed: run.splits.count, x: x, z: z)
        if racePosition != place { racePosition = place }
    }

    func finishGrandPrix() {
        guard let race = cupRace, raceResult == nil, courseRace?.complete == true else { return }
        let times = [raceElapsed] + race.drivers.map(\.finishTime)
        let order = GPGrid.order(times)
        let rank = order.firstIndex(of: 0)! + 1
        var reward = race.tier.scale(race.course.prize * GPGrid.points[rank - 1] / 10)
        if let entry = race.entry {
            let unlocked = cupBook.gold(entry.cup)
            guard let board = cupBook.record(entry, round: race.round, times: times) else { return }
            race.board = board
            if race.final {
                let overall = board.order.firstIndex(of: 0)!
                reward += entry.purse * [100, 50, 25, 0][overall] / 100
                if overall == 0 && !unlocked { race.newWrap = GarageLook.Wrap.prize(entry.cup).title }
            }
        }
        race.order = order
        race.times = times
        racePosition = rank
        completeEvent(won: rank == 1, distance: race.course.count, title: race.title, reward: reward)
    }
}
