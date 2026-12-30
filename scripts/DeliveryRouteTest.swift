import Foundation

@main
struct DeliveryRouteTest {
    static func main() {
        let jobs = DeliveryJob.all
        precondition(Set(jobs.map(\.id)).count == jobs.count)
        for job in jobs {
            let path = job.path
            precondition(path.first == job.stops.first?.point && path.last == job.stops.last?.point)
            precondition(job.stops.allSatisfy { $0.point == $0.point.snapped })
            precondition(job.seconds > job.fastTime && job.fastTime > 0 && job.pay > 0)
            for (a, b) in zip(path, path.dropFirst()) {
                let vertical = a.x == b.x && CityMapGeometry.roads.contains(a.x)
                let horizontal = a.z == b.z && CityMapGeometry.roads.contains(a.z)
                precondition(a != b && (vertical || horizontal))
            }
            // The next drop must carry the driver forward or around a
            // corner, never double back immediately after a handoff.
            for i in 1..<(path.count - 1) {
                let a = path[i - 1]
                let b = path[i]
                let c = path[i + 1]
                let dot = (b.x - a.x) * (c.x - b.x) + (b.z - a.z) * (c.z - b.z)
                precondition(dot >= 0, "\(job.name) requires a U-turn")
            }
        }
        precondition(StreetLevel.all.count == StreetLevel.chapters.count * StreetLevel.perChapter)
        for (offset, level) in StreetLevel.all.enumerated() {
            precondition(level.id == offset + 1 && level.seconds <= 180)
            precondition(level.goldTime > 0 && level.goldTime < level.silverTime && level.silverTime < level.seconds)
            precondition(level.stars(nil) == 0 && level.stars(Double(level.seconds)) == 1)
            precondition(level.stars(Double(level.silverTime)) == 2 && level.stars(Double(level.goldTime)) == 3)
            if case .combo(let goals) = level.goal {
                precondition(level.id > 18 && (2...3).contains(goals.count))
                precondition(Set(goals.map(\.metric)).count == goals.count && level.target == goals.count)
                // Check every subset, including finishing requirements out of
                // order and a score one unit short of each individual target.
                for mask in 0..<(1 << goals.count) {
                    var run = Career.Stats()
                    var drift = 0
                    for (i, goal) in goals.enumerated() {
                        let value = goal.amount - (mask & (1 << i) == 0 ? 1 : 0)
                        switch goal.metric {
                        case .meters: run.meters = Double(value)
                        case .speed: run.topSpeed = value
                        case .boost: run.nitroMeters = Double(value)
                        case .fast: run.fastMeters = Double(value)
                        case .drift: drift = value
                        default: preconditionFailure("Unexpected campaign goal")
                        }
                    }
                    let progress = level.progress(meters: 0, speed: 0, drift: drift, run: run)
                    precondition(progress == mask.nonzeroBitCount)
                    let detail = level.liveScore(progress, drift: drift, run: run)
                    if progress == level.target {
                        precondition(detail == level.score(level.target))
                    } else {
                        let next = goals.indices.first { mask & (1 << $0) == 0 }!
                        precondition(detail.contains("\(goals[next].amount - 1)/\(goals[next].amount) "))
                    }
                }
            } else {
                precondition(level.id <= 18)
            }
        }
        print("PASS: delivery routes, stop order, medal thresholds, campaign IDs and all combo goal subsets")
    }
}
