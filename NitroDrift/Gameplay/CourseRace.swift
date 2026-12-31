import Foundation

struct CourseRace {
    let course: CustomCourse
    let prior: CourseTime?
    let day: Int
    private(set) var splits = [Double]()
    var bonus = 0
    var currentIndex: Int { splits.count % course.gates.count }
    var lap: Int { min(course.laps, 1 + splits.count / course.gates.count) }
    var complete: Bool { splits.count == course.count }
    var next: StreetPoint? { complete ? nil : CustomCourse.point(course.gates[currentIndex]) }
    var nextLabel: String { splits.count + 1 == course.count ? "Finish" : "Gate \(currentIndex + 1)" }
    var progress: String {
        let text = "\(splits.count)/\(course.count)"
        return course.laps > 1 ? "LAP \(lap)/\(course.laps)  •  \(text)" : "\(text) GATES"
    }

    /// Announce turns before the driver reaches the gate. At a lap seam
    /// the next destination is the first gate, never the launch line.
    var turn: String? {
        guard splits.count + 1 < course.count, let next else { return nil }
        let last = CustomCourse.point(currentIndex == 0 ? CustomCourse.start : course.gates[currentIndex - 1])
        let after = CustomCourse.point(course.gates[(currentIndex + 1) % course.gates.count])
        let cross = (next.x - last.x) * (after.z - next.z) - (next.z - last.z) * (after.x - next.x)
        return cross == 0 ? "arrow.up" : cross > 0 ? "arrow.turn.up.right" : "arrow.turn.up.left"
    }

    mutating func pass(_ seconds: Double) -> String {
        let index = splits.count
        let name = currentIndex == course.gates.count - 1 && course.laps > 1 ? "Lap \(lap)" : nextLabel
        splits.append(seconds)
        if let prior {
            return name + String(format: "   %+.2f s vs best", seconds - prior.splits[index])
        }
        return name + String(format: "   %.2f s", seconds)
    }
}

extension GameSession {
    func runCourse(_ route: CustomCourse) {
        guard route.ready else { return }
        selectedCourse = route
        courseBook.draft = route
        start(.lab)
    }

    func checkCourseTimeout() {
        guard let run = courseRace, raceElapsed >= Double(run.course.seconds), raceResult == nil else { return }
        completeEvent(won: false, distance: run.splits.count, title: "TIME’S UP", reward: 0)
    }

    func observeCourse(x: Double, z: Double) {
        guard var run = courseRace, let point = run.next, raceElapsed > 0, raceElapsed <= Double(run.course.seconds),
              hypot(x - point.x, z - point.z) < 15 else { return }
        let message = run.pass(raceElapsed)
        if run.complete {
            if mode == .cup {
                courseRace = run
                finishGrandPrix()
                return
            }
            run.bonus = courseBook.finish(run.course, splits: run.splits, day: run.day)
            courseRace = run
            completeEvent(won: true, distance: run.splits.count,
                          title: run.bonus > 0 ? "DAILY CLEAR" : "ROUTE CLEAR",
                          reward: run.course.prize + run.bonus)
        } else {
            courseRace = run
            refreshRoute()
            if let gp = cupRace {
                let index = run.splits.count - 1
                let leader = gp.drivers.indices.min { gp.drivers[$0].split(index) < gp.drivers[$1].split(index) }!
                let gap = raceElapsed - gp.drivers[leader].split(index)
                let text = String(format: "%+.2f s", gap)
                let checkpoint = index % run.course.gates.count + 1
                let name = checkpoint == run.course.gates.count ? "Lap \(run.lap - 1)" : "Gate \(checkpoint)"
                notice("\(name)  •  \(text) vs \(GPGrid.names[leader + 1])")
            } else {
                notice(message)
            }
            feedback(.light)
            if soundEnabled { AudioDirector.shared.play(.checkpoint) }
        }
    }
}
