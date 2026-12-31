import Foundation

/// A non-contact opponent. Solve the race once, then sample the same timeline
/// the player uses for splits. Pausing or dropping a frame cannot alter a result.
struct CupDriver {
    private typealias Point = SIMD2<Double>
    private let course: CustomCourse
    private let sections: [Section]
    private let crossings: [Double]
    private var sectionIndex = 0
    private(set) var x = 0.0
    private(set) var z = 35.0
    private(set) var heading = 0.0
    private(set) var speed = 0.0
    private(set) var passed = 0
    let finishTime: Double
    func split(_ index: Int) -> Double { crossings[index] }
    var finished: Bool { passed == course.count }
    var progress: Double { Self.progress(course: course, passed: passed, x: x, z: z) }

    /// Use the same metric for all cars. Count only ordered gates and clamp
    /// the fractional leg, so taking a shortcut can't earn an unvisited gate.
    static func progress(course: CustomCourse, passed: Int, x: Double, z: Double) -> Double {
        let n = min(course.count, max(0, passed))
        guard n < course.count else { return Double(n) }
        let from = n == 0 ? StreetPoint(0, 35) : CustomCourse.point(course.gates[(n - 1) % course.gates.count])
        let to = CustomCourse.point(course.gates[n % course.gates.count])
        let length = from.distance(to) - (n == 0 ? 15 : 0)
        let remaining = hypot(to.x - x, to.z - z) - 15
        return Double(n) + min(0.999999, max(0, 1 - remaining / length))
    }

    /// A section runs from the exit of one bend to the exit of the next.
    /// Straight-through gates don't force a brake application or speed reset.
    private struct Section {
        let start: Double
        let origin: Point
        let axis: Point
        let heading: Double
        let length: Double
        let initial: Double
        let acceleration: Double
        let braking: Double
        let peak: Double
        let exitSpeed: Double
        let accelerateFor: Double
        let brakeFor: Double
        let straightTime: Double
        let turn: Double
        let radius: Double
        var end: Double { start + straightTime + radius * (.pi / 2) / exitSpeed }

        init(start: Double, origin: Point, axis: Point, heading: Double, length: Double,
             initial: Double, acceleration: Double, braking: Double, topSpeed: Double,
             turn: Double, radius: Double, lateral: Double) {
            self.start = start
            self.origin = origin
            self.axis = axis
            self.heading = heading
            self.length = length
            self.initial = initial
            self.acceleration = acceleration
            self.braking = braking
            self.turn = turn
            self.radius = radius
            // v² = u² + 2as. Intersect the acceleration and braking curves
            // to find the latest safe braking point, with a cruise if capped.
            let attainable = initial * initial + 2 * acceleration * length
            let exit = turn == 0 ? min(topSpeed, sqrt(attainable)) : sqrt(lateral * radius)
            let intersection = (braking * attainable + acceleration * exit * exit) / (acceleration + braking)
            let fast = max(exit, min(topSpeed, sqrt(intersection)))
            let up = (fast - initial) / acceleration
            let down = (fast - exit) / braking
            let rampMeters = 0.5 * ((fast + initial) * up + (fast + exit) * down)
            peak = fast
            exitSpeed = exit
            accelerateFor = up
            brakeFor = down
            straightTime = up + down + max(0, length - rampMeters) / fast
        }

        func time(at meters: Double) -> Double {
            let upMeters = accelerateFor * (peak + initial) * 0.5
            if meters <= upMeters {
                return start + (sqrt(initial * initial + 2 * acceleration * meters) - initial) / acceleration
            }
            let remaining = length - meters
            if remaining < brakeFor * (peak + exitSpeed) * 0.5 {
                let speed = sqrt(exitSpeed * exitSpeed + 2 * braking * remaining)
                return start + straightTime - (speed - exitSpeed) / braking
            }
            return start + accelerateFor + (meters - upMeters) / peak
        }

        func sample(_ elapsed: Double) -> (Point, Double, Double) {
            let t = elapsed - start
            if t <= 0 { return (origin, heading, initial) }
            if t < accelerateFor {
                let v = initial + acceleration * t
                return (origin + axis * (0.5 * (initial + v) * t), heading, v)
            }
            if t < straightTime - brakeFor {
                let distance = peak * t - 0.5 * (peak - initial) * accelerateFor
                return (origin + axis * distance, heading, peak)
            }
            if t < straightTime || turn == 0 {
                let left = max(0, straightTime - t)
                let v = exitSpeed + left * braking
                let distance = length - left * (exitSpeed + v) * 0.5
                return (origin + axis * distance, heading, v)
            }
            // A tangent quarter-circle keeps speed and heading continuous.
            let theta = (t - straightTime) * exitSpeed / radius
            let along = length + radius * sin(theta)
            let across = radius * (1 - cos(theta)) * turn
            let position = origin + axis * along + Point(-axis.y, axis.x) * across
            return (position, heading + turn * theta, exitSpeed)
        }
    }

    init(course: CustomCourse, index: Int, difficulty: Int, wet: Bool = false, round: Int = 0) {
        precondition(course.ready)
        self.course = course
        let slot = min(2, max(0, index))
        let level = min(2, max(0, difficulty))
        let form = (slot + max(0, round) % 3) % 3
        let lane = [-5.1, -1.4, 4.5][slot]
        let bias = [-0.035, 0.035, -0.09][form]
        let top = [41.0, 50, 56][level] * (1 + 0.65 * bias) * (wet ? 0.96 : 1)
        let brakes = [3.5, 5.0, 6.6][level] * (1 + bias) * (wet ? 0.78 : 1)
        var time = [0.32, 0.16, 0.22][form] + [0.14, 0.06, 0][level]
        var position = Point(lane, [30.0, 22, 26][slot])
        var axis = Point(0, -1)
        var yaw = 0.0
        var velocity = 0.0
        var paths = [Section]()
        var times = [Double]()
        var intermediate = [Double]()
        let centerRadius = 18.0
        // The player enters a circle of radius 15 m. Keep the last sample
        // just inside its open boundary even after floating point rounding.
        let gateRadius = 15.0 - 1e-8
        let crossingOffset = sqrt(gateRadius * gateRadius - lane * lane)
        for i in 0..<course.count {
            let gate = CustomCourse.point(course.gates[i % course.gates.count])
            let dx = gate.x - position.x, dz = gate.z - position.y
            let distance = dx * axis.x + dz * axis.y
            let final = i + 1 == course.count
            var next = axis
            if !final {
                let after = CustomCourse.point(course.gates[(i + 1) % course.gates.count])
                next = Point(after.x - gate.x, after.z - gate.z) / gate.distance(after)
                if next == axis {
                    intermediate.append(distance - crossingOffset)
                    continue
                }
            }

            let turn = axis.x * next.y - axis.y * next.x
            let radius = final ? 0 : centerRadius - turn * lane
            let length = distance - (final ? crossingOffset : centerRadius)
            let variation = sin(Double(i + 2) * 1.7 + Double(slot * 2) + Double(round)) * 0.042
            let pace = 1 + bias + variation
            let acceleration = [3.25, 4.05, 5.12][level] * pace * (wet ? 0.83 : 1)
            let lateral = [4.75, 6.35, 8.6][level] * pace * (wet ? 0.76 : 1)
            let section = Section(start: time, origin: position, axis: axis, heading: yaw,
                                  length: length, initial: velocity, acceleration: acceleration,
                                  braking: brakes, topSpeed: top, turn: turn, radius: radius, lateral: lateral)
            paths.append(section)
            for meters in intermediate { times.append(section.time(at: meters)) }
            intermediate.removeAll(keepingCapacity: true)
            time = section.end
            if final {
                times.append(time)
                break
            }
            // The turn and gate circles intersect before the apex. Find
            // that first contact even if a slow frame spans the whole bend.
            let diagonal = centerRadius * sqrt(2.0)
            let numerator = diagonal * diagonal + radius * radius - gateRadius * gateRadius
            let angle = Double.pi / 4 - acos(numerator / (2 * diagonal * radius))
            times.append(section.start + section.straightTime + angle * radius / section.exitSpeed)
            position = section.sample(time).0
            yaw += turn * (.pi / 2)
            velocity = section.exitSpeed
            axis = next
        }
        sections = paths
        crossings = times
        finishTime = time
        update(elapsed: 0)
    }

    mutating func update(elapsed: Double) {
        let time = min(finishTime, max(0, elapsed))
        while sectionIndex > 0 && sections[sectionIndex].start > time { sectionIndex -= 1 }
        while sectionIndex + 1 < sections.count && sections[sectionIndex].end <= time { sectionIndex += 1 }
        while passed > 0 && crossings[passed - 1] > time { passed -= 1 }
        while passed < crossings.count && crossings[passed] <= time { passed += 1 }
        let (position, yaw, velocity) = sections[sectionIndex].sample(time)
        x = position.x
        z = position.y
        heading = yaw
        speed = finished ? 0 : velocity
    }
}
