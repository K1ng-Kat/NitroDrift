import Foundation

// Standalone input stub lets us compile and exercise the pure physics core
// without launching SwiftUI/SceneKit or requiring an iOS simulator.
struct DriverInput {
    var left = false, right = false, gas = false, brake = false, nitro = false
    var handbrake = false
    var analogSteering = 0.0, analogThrottle = 0.0, analogBrake = 0.0
    var gamepadHandbrake = false, gamepadNitro = false
}

@main
struct PhysicsSmoke {
    static func main() {
        var car = CarDynamics()
        let dt = 1.0 / 120.0
        var gas = DriverInput()
        gas.gas = true
        for _ in 0..<720 {
            _ = car.step(dt: dt, input: gas, engine: 1, handling: 1,
                         brakes: 0, carTier: 0, assist: true, boosting: false)
        }
        precondition(car.speed > 10 && car.speed < 65,
                     "Acceleration should be gradual, in plausible m/s range")
        precondition(car.rpm >= 875 && car.rpm <= 7050, "RPM outside drivetrain envelope")
        precondition(car.gear >= 1 && car.gear <= 6, "Invalid gear")
        let previousSpeed = car.speed
        var braking = DriverInput()
        braking.brake = true
        for _ in 0..<360 {
            _ = car.step(dt: dt, input: braking, engine: 1, handling: 1,
                         brakes: 2, carTier: 0, assist: true, boosting: false)
        }
        precondition(abs(car.speed) < previousSpeed * 0.35, "Braking ineffective")
        precondition(car.x.isFinite && car.z.isFinite && car.heading.isFinite,
                     "Physics must never emit NaN or infinity")

        func corner(_ wet: Bool) -> Double {
            var vehicle = CarDynamics()
            vehicle.speed = 24
            var input = DriverInput()
            input.analogSteering = 0.65
            for _ in 0..<180 {
                _ = vehicle.step(dt: dt, input: input, engine: 0,
                                 handling: 1, brakes: 0, carTier: 0,
                                 assist: false, boosting: false,
                                 surfaceGrip: wet ? 0.73 : 1.0)
            }
            precondition(vehicle.heading.isFinite && vehicle.lateralSpeed.isFinite,
                         "Cornering must remain finite")
            return abs(vehicle.heading)
        }
        let dryYaw = corner(false)
        let wetYaw = corner(true)
        precondition(abs(dryYaw - wetYaw) > 0.02,
                     "Wet surfaces must alter grip and cornering")

        // Regression: the regular brake must never behave like a locked
        // handbrake and throw the car sideways when steering is released.
        for wet in [false, true] {
            var stop = CarDynamics()
            stop.speed = 26.0
            stop.lateralSpeed = 1.5
            stop.yawRate = 0.27
            let originalHeading = stop.heading
            var footBrake = DriverInput()
            footBrake.brake = true
            for frame in 0..<480 {
                let state = stop.step(dt: dt, input: footBrake,
                                      engine: 1, handling: 1, brakes: 0,
                                      carTier: 0, assist: true, boosting: false,
                                      surfaceGrip: wet ? 0.73 : 1.0)
                precondition(state.speed.isFinite && state.slipAngle.isFinite)
                precondition(abs(stop.yawRate) < 1.0,
                             "Regular brake caused runaway yaw at frame \(frame)")
            }
            precondition(abs(stop.speed) < 7, "Foot brake did not stop car")
            precondition(abs(stop.heading - originalHeading) < 0.45,
                         "Regular brake swung car sideways")
            precondition(abs(stop.yawRate) < 0.08, "Car still spins while braking")
        }
        // Left/right holding, then releasing and braking should be stable.
        var releaseTest = CarDynamics()
        releaseTest.speed = 20
        var turn = DriverInput()
        turn.left = true
        for _ in 0..<42 {
            _ = releaseTest.step(dt: dt, input: turn,
                                  engine: 0, handling: 0, brakes: 0, carTier: 0,
                                  assist: true, boosting: false)
        }
        var stopStraight = DriverInput()
        stopStraight.brake = true
        for _ in 0..<150 {
            let state = releaseTest.step(dt: dt, input: stopStraight,
                                          engine: 0, handling: 0, brakes: 0, carTier: 0,
                                          assist: true, boosting: false)
            precondition(state.heading.isFinite && abs(releaseTest.yawRate) < 1.0,
                         "Sudden spin after turn-release and brake")
        }

        var handbrake = DriverInput()
        handbrake.analogThrottle = 0.65
        handbrake.analogSteering = -0.4
        handbrake.gamepadHandbrake = true
        for _ in 0..<400 {
            let frame = car.step(dt: dt, input: handbrake, engine: 2,
                                 handling: 1, brakes: 0, carTier: 1,
                                 assist: false, boosting: false,
                                 surfaceGrip: 0.73)
            precondition(frame.speed.isFinite && frame.slipAngle.isFinite,
                         "Analog handbrake physics must be finite")
        }
        // Hold the accelerator throughout. Previously a 100 ms steering
        // tap could keep the car turning for seconds on wet pavement.
        for hz in [90, 100, 120] {
            for grip in [0.73, 1.0] {
                for speed in [6.0, 20, 45, 60] {
                    for direction in [-1.0, 1.0] {
                        var driver = gas
                        driver.left = direction < 0
                        driver.right = direction > 0
                        var vehicle = CarDynamics()
                        vehicle.speed = speed
                        vehicle.gear = 1 + Int(speed / 16)
                        func drive(_ frames: Int) {
                            for _ in 0..<frames {
                                _ = vehicle.step(dt: 1 / Double(hz), input: driver,
                                                 engine: 0, handling: 0, brakes: 0,
                                                 carTier: 0, assist: true, boosting: false,
                                                 surfaceGrip: grip)
                            }
                        }
                        drive(hz / 10)
                        driver = gas
                        drive(3 * hz / 10)
                        let settled = vehicle.heading
                        drive(17 * hz / 10)
                        precondition((0.004...0.060).contains(vehicle.heading * direction),
                                     "A short steering tap must produce a small correction")
                        precondition(abs(vehicle.heading - settled) < 0.002,
                                     "Car kept turning after release under throttle")
                        // Holding the stick should still turn decisively.
                        driver.analogSteering = direction
                        drive(hz)
                        precondition((vehicle.heading - settled) * direction > 0.075)
                        driver.analogSteering = -direction
                        drive(hz / 4)
                        precondition(vehicle.yawRate * direction < 0, "Countersteer too slow")
                    }
                }
            }
        }
        var sliding = CarDynamics()
        sliding.speed = 20
        var drift = gas
        drift.handbrake = true
        drift.right = true
        var peakSlip = 0.0
        for _ in 0..<120 {
            let f = sliding.step(dt: dt, input: drift, engine: 0, handling: 0,
                                 brakes: 0, carTier: 0, assist: true, boosting: false,
                                 surfaceGrip: 0.73)
            peakSlip = max(peakSlip, abs(f.slipAngle))
        }
        precondition(peakSlip > 0.075, "Steering assist suppressed an intentional drift")
        print("PASS: assisted steering taps, release under throttle, countersteer and drift")

        // Wall contacts must stay on the road and preserve a legal exit.
        func streetStep(_ c: inout CarDynamics, _ input: DriverInput, wet: Bool = false) -> CarDynamics.Frame {
            let f = c.step(dt: dt, input: input, engine: 0, handling: 0, brakes: 0,
                           carTier: 0, assist: true, boosting: false,
                           surfaceGrip: wet ? 0.73 : 1, streetBounds: true)
            let dx = abs(f.x - (f.x / 150).rounded() * 150)
            let dz = abs(f.z - (f.z / 150).rounded() * 150)
            precondition(max(abs(f.x), abs(f.z)) < 497 && min(dx, dz) <= 10.900001)
            return f
        }
        for steer in [-1.0, 0, 1] {
            var strike = CarDynamics()
            strike.x = 10.89
            strike.heading = .pi / 2
            strike.speed = 25
            var escape = gas
            escape.analogSteering = steer
            var impacts = 0
            for _ in 0..<180 {
                if streetStep(&strike, escape, wet: true).hitWall { impacts += 1 }
            }
            precondition(impacts == 1 && strike.x < 10.8 && abs(strike.z - 35) > 1)
            precondition(steer == 0 || (strike.z - 35) * steer > 0, "Wrong recovery direction")
        }
        var stopped = CarDynamics()
        stopped.x = 10.9
        stopped.heading = .pi / 2
        for _ in 0..<90 { _ = streetStep(&stopped, turn) }
        precondition(stopped.speed == 0 && abs(stopped.heading) < 0.2, "Cannot steer off wall at rest")
        var scrape = CarDynamics()
        scrape.x = 10.89
        scrape.speed = 25
        scrape.heading = 0.15
        for _ in 0..<30 { _ = streetStep(&scrape, gas) }
        precondition(scrape.speed > 20 && scrape.z < 30, "Lost tangential speed on sideswipe")
        for side in [-1.0, 1.0] {
            var corner = CarDynamics()
            corner.x = side * 496.99
            corner.z = 10.89
            corner.speed = 25
            corner.heading = side * 0.75 * .pi
            for _ in 0..<240 { _ = streetStep(&corner, gas) }
            precondition(abs(corner.x) < 490, "Pinned in map corner")
        }
        print("PASS: wall slides, steering at rest, head-on exits and dead-end corners")

        for hz in [90, 120] {
            for wet in [false, true] {
                var c = CarDynamics()
                c.speed = 12
                c.gear = 3
                func drive(_ input: DriverInput, _ steps: Int) {
                    for _ in 0..<steps {
                        // The live game takes a zero-duration sample before integrating.
                        for seconds in [0.0, 1.0 / Double(hz)] {
                            let state = c.step(dt: seconds, input: input, engine: 0, handling: 1,
                                               brakes: 0, carTier: 0, assist: true, boosting: false,
                                               surfaceGrip: wet ? 0.73 : 1.0)
                            precondition(state.speed >= -8 && state.rpm.isFinite)
                            precondition(state.speed >= 0 || state.gear == -1)
                        }
                    }
                }
                var pedal = DriverInput()
                if wet { pedal.analogBrake = 0.8 } else { pedal.brake = true }
                for _ in 0..<(hz * 6) where c.speed > 0 { drive(pedal, 1) }
                precondition(c.speed == 0 && c.gear > 0, "Brake must actually stop before reversing")
                drive(pedal, hz / 5)
                precondition(c.speed == 0, "Reverse engaged too early")
                let stoppedZ = c.z
                drive(pedal, 4 * hz)
                precondition(c.z > stoppedZ + 10 && c.speed == -8 && c.gear == -1)
                let straight = c
                for sign in [-1.0, 1.0] {
                    c = straight
                    pedal.analogSteering = sign
                    drive(pedal, hz / 2)
                    precondition(c.heading * sign < -0.1 && c.x * sign > 0.1, "Reverse steering direction")
                }
                c = straight
                drive(DriverInput(), hz / 2)
                precondition(c.speed > -8 && c.speed < 0, "Must coast on release")
                drive(gas, 2 * hz)
                precondition(c.gear > 0 && c.speed > 0, "Gas did not shift back to forward")
                c.reset()
                drive(braking, hz / 5)
                drive(DriverInput(), hz)
                drive(braking, hz / 5)
                precondition(c.speed == 0, "Separate brake taps must not accumulate")
                var overlap = braking
                overlap.gas = true
                drive(overlap, hz)
                precondition(c.speed >= 0 && c.gear > 0)
                overlap.gas = false
                overlap.gamepadHandbrake = true
                drive(overlap, hz)
                precondition(c.speed == 0 && c.gear > 0, "Handbrake must not engage reverse")
            }
        }
        var backing = CarDynamics()
        backing.x = 10.9
        backing.heading = .pi / 2
        for _ in 0..<180 { _ = streetStep(&backing, braking) }
        precondition(backing.x < 9 && backing.speed < 0, "Cannot back away from a wall")
        for _ in 0..<600 { _ = streetStep(&backing, braking) }
        precondition(backing.x == -10.9 && backing.speed == 0, "Reverse must stop against the opposite wall")
        for _ in 0..<120 { _ = streetStep(&backing, gas) }
        precondition(backing.x > -10 && backing.speed > 0 && backing.gear == 1)
        print("PASS: held brake, analog reverse, steering, pedal release, wall contacts and return to drive")
        print("PASS: acceleration, braking, gears, cornering, wet grip, controller and stability")
    }
}
