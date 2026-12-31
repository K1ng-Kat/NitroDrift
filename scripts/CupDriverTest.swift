import Foundation

// Standalone equivalent of the physics harness. Build alongside CarDynamics.swift.
struct DriverInput {
    var left = false, right = false, gas = false, brake = false, nitro = false
    var handbrake = false
    var analogSteering = 0.0, analogThrottle = 0.0, analogBrake = 0.0
    var gamepadHandbrake = false, gamepadNitro = false
}

@main
struct CupDriverTest {
    static func sprint(wet: Bool, upgraded: Bool) -> Double {
        var car = CarDynamics()
        var input = DriverInput()
        input.gas = true
        let dt = 1.0 / 120.0
        let level = upgraded ? 5 : 0
        let gate = CustomCourse.point(3)
        for i in 1...3600 {
            _ = car.step(dt: dt, input: input, engine: level, handling: level,
                         brakes: level, carTier: upgraded ? 2 : 0,
                         assist: true, boosting: false, surfaceGrip: wet ? 0.73 : 1, streetBounds: true)
            if hypot(car.x - gate.x, car.z - gate.z) < 15 { return Double(i) * dt }
        }
        preconditionFailure("Player never reached the third gate")
    }

    static func verify(_ route: CustomCourse, index: Int, wet: Bool, level: Int, rate: Int) {
        var bot = CupDriver(course: route, index: index, difficulty: level, wet: wet)
        let dt = 1.0 / Double(rate)
        precondition(bot.finishTime > 0 && bot.finishTime < Double(route.seconds))
        var progress = bot.progress
        var crossed = 0
        let initial = bot
        for i in 1...Int(ceil(bot.finishTime / dt)) {
            let x = bot.x, z = bot.z, yaw = bot.heading
            let time = Double(i) / Double(rate)
            bot.update(elapsed: time)
            precondition(bot.progress >= progress - 1e-8 && bot.progress <= Double(route.count))
            progress = bot.progress
            precondition(bot.speed >= 0 && bot.speed < 60)
            precondition(hypot(bot.x - x, bot.z - z) <= 60 * dt)
            precondition(abs(bot.heading - yaw) <= 1.15 * dt)
            let dx = abs(bot.x - (bot.x / 150).rounded() * 150)
            let dz = abs(bot.z - (bot.z / 150).rounded() * 150)
            precondition(min(dx, dz) < 10.9 && max(abs(bot.x), abs(bot.z)) < 497)
            if crossed < route.count {
                let target = CustomCourse.point(route.gates[crossed % route.gates.count])
                if hypot(target.x - bot.x, target.z - bot.z) < 15 { crossed += 1 }
            }
            precondition(bot.passed == crossed, "Missed gate on \(route.code)")
            if i.isMultiple(of: rate) {
                var seek = initial
                seek.update(elapsed: time)
                precondition(seek.x == bot.x && seek.z == bot.z && seek.passed == bot.passed)
            }
        }
        precondition(bot.finished && crossed == route.count && bot.speed == 0)
        bot.update(elapsed: bot.finishTime - 0.0001)
        precondition(!bot.finished && bot.passed == route.count - 1)
        bot.update(elapsed: bot.finishTime)
        precondition(bot.finished && bot.progress == Double(route.count))
        bot.update(elapsed: 0)
        precondition(bot.x == initial.x && bot.z == initial.z && bot.passed == 0)
    }

    static func main() {
        let straight = CustomCourse(code: "ND1-D3D2D1")!
        let shortLoop = CustomCourse(code: "ND3-D3C3C4D4")!
        let switchbacks = CustomCourse(code: "ND1-D1A1A2G2G3A3A4G4G5A5")!
        precondition(CupDriver.progress(course: straight, passed: 0, x: 0, z: 35) == 0)
        for wet in [false, true] {
            let stock = sprint(wet: wet, upgraded: false)
            let tuned = sprint(wet: wet, upgraded: true)
            for round in 0..<3 {
                let fastest = (0...2).map { level in
                    (0..<3).map { i in
                        CupDriver(course: straight, index: i, difficulty: level, wet: wet, round: round).finishTime
                    }.min()!
                }
                precondition(stock < fastest[0] && abs(stock - fastest[1]) < 1.1)
                precondition(tuned < fastest[2] && fastest[2] < stock)
            }
            for rate in [30, 60, 120] {
                for index in 0..<3 {
                    for course in [straight, shortLoop, switchbacks] {
                        verify(course, index: index, wet: wet, level: index, rate: rate)
                    }
                }
            }
        }
        let courses = CustomCourse.featured.map(\.route) + (1...162).map { CustomCourse.daily($0) }
        for course in courses {
            for index in 0..<3 {
                var previous = Double.infinity
                for level in 0...2 {
                    let dry = CupDriver(course: course, index: index, difficulty: level)
                    let wet = CupDriver(course: course, index: index, difficulty: level, wet: true)
                    precondition(wet.finishTime < Double(course.seconds))
                    precondition(dry.finishTime < previous && dry.finishTime < wet.finishTime)
                    previous = dry.finishTime
                }
            }
        }
        print("PASS: three rivals, player sprint pace, gate timing, laps, weather and deterministic 30/60/120 Hz")
    }
}
