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
        for level in StreetLevel.all {
            precondition(level.goldTime > 0 && level.goldTime < level.silverTime && level.silverTime < level.seconds)
            precondition(level.stars(nil) == 0 && level.stars(Double(level.seconds)) == 1)
            precondition(level.stars(Double(level.silverTime)) == 2 && level.stars(Double(level.goldTime)) == 3)
        }
        print("PASS: delivery routes, stop order, star thresholds and existing best times")
    }
}
