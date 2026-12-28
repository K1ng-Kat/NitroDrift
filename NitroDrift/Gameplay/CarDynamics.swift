import Foundation

/// Rear-wheel-drive, single-track vehicle model, metres / seconds / kilograms.
/// This is a real force-based *approximation*, not an authoritative tire simulator.
/// The tire model includes front/rear slip, load transfer, grip saturation and
/// driveline RPM / shifts; the game advances it in small fixed substeps.
struct CarDynamics {
    var x = 0.0
    var z = 35.0
    var heading = 0.0
    var speed = 0.0 // Signed longitudinal metres per second. Reverse is negative.
    var lateralSpeed = 0.0
    var yawRate = 0.0
    var steerAngle = 0.0
    var bodyRoll = 0.0
    var bodyPitch = 0.0
    var rpm = 900.0
    var gear = 1
    var shiftTime = 0.0

    private let wheelbase = 2.72
    private let frontArm = 1.28
    private let rearArm = 1.44
    private let wheelRadius = 0.335
    private let gravity = 9.81

    private var wallHeading: Double?
    private var contactTime = 0.0
    private var reverseHold = 0.0

    struct Frame {
        let x: Double
        let z: Double
        let heading: Double
        let speed: Double
        let steering: Double
        let slipAngle: Double
        let roll: Double
        let pitch: Double
        let rpm: Double
        let gear: Int
        let lateralG: Double
        let gripUsage: Double
        let hitWall: Bool
    }

    mutating func reset() { self = CarDynamics() }

    mutating func impact(strength: Double) {
        let loss = max(0.08, 1 - min(0.95, max(0, strength)))
        speed *= loss
        lateralSpeed *= loss * 0.65
        yawRate *= loss * 0.65
    }

    private func clamp(_ value: Double, _ minValue: Double, _ maxValue: Double) -> Double {
        max(minValue, min(maxValue, value))
    }

    mutating func step(dt: Double, input: DriverInput,
                       engine: Int, handling: Int, brakes: Int,
                       carTier: Int, assist: Bool, boosting: Bool,
                       surfaceGrip: Double = 1.0, streetBounds: Bool = false) -> Frame {
        let dt = clamp(dt, 0, 1.0 / 45.0)
        let mass = 1390.0 + Double(carTier) * 95
        let inertia = mass * 1.85
        let cgHeight = 0.53
        let throttle = clamp(max(input.gas ? 1.0 : 0.0, input.analogThrottle), 0, 1)
        let brake = clamp(max(input.brake ? 1.0 : 0.0, input.analogBrake), 0, 1)
        let steeringInput = clamp(Double((input.right ? 1 : 0) - (input.left ? 1 : 0))
                                  + input.analogSteering, -1, 1)
        let handbrake = input.handbrake || input.gamepadHandbrake
        // Require a continuous hold *after* the stop. A tap, throttle overlap
        // or a handbrake drift must never shift into reverse.
        let wantsReverse = brake >= 0.05 && throttle < 0.05 && !handbrake
        reverseHold = wantsReverse && speed == 0 ? reverseHold + dt : 0
        if speed < 0 || (wantsReverse && (gear == -1 || reverseHold >= 0.25)) {
            return reverseStep(dt: dt, drive: wantsReverse ? brake : 0,
                               stop: handbrake ? 1 : throttle, steer: steeringInput,
                               grip: surfaceGrip, streetBounds: streetBounds)
        }
        if gear == -1 { gear = 1 }
        let steeringAssist = assist && !handbrake
        let gears = [3.47, 2.17, 1.56, 1.16, 0.87, 0.70]
        let finalDrive = 3.34
        let gearboxEfficiency = 0.86
        let idleRPM = 875.0
        let redline = 7050.0
        let ratio = gears[max(0, min(5, gear - 1))] * finalDrive
        let wheelsRPM = max(0, speed) / (2 * .pi * wheelRadius) * 60
        let coupledRPM = wheelsRPM * ratio

        shiftTime = max(0, shiftTime - dt)
        if shiftTime <= 0 {
            if coupledRPM > 6600 && gear < 6 {
                gear += 1
                shiftTime = 0.18
            } else if coupledRPM < 1900 && gear > 1 {
                gear -= 1
                shiftTime = 0.13
            }
        }
        let currentRatio = gears[gear - 1] * finalDrive
        // At rest, the automatic transmission acts as if the clutch slips.
        rpm = clamp(max(idleRPM + throttle * 420, wheelsRPM * currentRatio), idleRPM, redline)
        let normalized = clamp(rpm / redline, 0, 1)
        let torqueShape = max(0.42, 1 - pow((normalized - 0.57) / 0.68, 2))
        let peakTorque = 360 + Double(engine) * 34 + Double(carTier) * 70
        let drivenTorque = peakTorque * torqueShape * throttle * (boosting ? 1.32 : 1)
        let wheelForce = shiftTime > 0 ? 0 : drivenTorque * currentRatio * gearboxEfficiency / wheelRadius
        // ABS-inspired service brake: reserve lateral tire grip for steering.
        let serviceBrakeTarget = brake * mass * (8.1 + Double(brakes) * 0.24)
        let aeroDrag = 0.5 * 1.225 * (0.62 + Double(carTier) * 0.035) * speed * abs(speed)
        let rollingResistance = speed > 0.15 ? 0.012 * mass * gravity : 0
        let engineBraking = throttle == 0 ? 300 + 14 * speed : 0

        let desiredLongitudinalForce = wheelForce - serviceBrakeTarget - aeroDrag
            - rollingResistance - engineBraking
        let mu = ((assist ? 1.04 : 0.91) + Double(handling) * 0.045) * clamp(surfaceGrip, 0.45, 1.2)
        let axleStaticFront = mass * gravity * rearArm / wheelbase
        let axleStaticRear = mass * gravity * frontArm / wheelbase
        let priorLongAcceleration = clamp(desiredLongitudinalForce / mass, -gravity, gravity)
        let transfer = mass * priorLongAcceleration * cgHeight / wheelbase
        let loadF = max(0.20 * mass * gravity, axleStaticFront - transfer)
        let loadR = max(0.20 * mass * gravity, axleStaticRear + transfer)
        // RWD: front-biased service brakes, with ABS-like force limits.
        // The rear handbrake is separate and CAN intentionally cause a slide.
        let maxFrontBrake = 0.72 * mu * loadF
        let maxRearBrake = 0.72 * mu * loadR
        let frontLong = -min(serviceBrakeTarget * 0.64, maxFrontBrake)
        let rearBrake = min(serviceBrakeTarget * 0.36, maxRearBrake)
        let rearHandbrake = handbrake ? mu * loadR * 0.85 : 0
        let rearLong = wheelForce - rearBrake - rearHandbrake
        let cappedFrontLong = clamp(frontLong, -mu * loadF, mu * loadF)
        // Full throttle can consume all available rear grip, leaving the
        // car turning long after steering is released. Reserve cornering
        // traction only while turning or gathering a slide.
        let maxRear = mu * loadR
        var driveLimit = maxRear
        if steeringAssist && rearLong > 0 {
            let demand = max(abs(steeringInput), abs(yawRate) * speed / (mu * gravity),
                             abs(lateralSpeed) * 0.45)
            let reserve = 0.80 * min(1, demand)
            driveLimit *= sqrt(1 - reserve * reserve)
        }
        let cappedRearLong = clamp(rearLong, -maxRear, driveLimit)
        let longitudinalForce = cappedFrontLong + cappedRearLong - aeroDrag
            - rollingResistance - engineBraking
        let acceleration = longitudinalForce / mass
        speed = max(0, speed + acceleration * dt)
        if throttle < 0.02 && speed < 0.22 { speed = 0 }

        // A realistic steering rack has less effective steering angle at
        // high speeds, and cannot snap instantly between full locks.
        let maxSteer = (0.53 - 0.35 * clamp(speed / 62, 0, 1))
            * (1 + Double(handling) * 0.013)
        var desiredSteer = maxSteer * steeringInput
        var response = 8.5
        if steeringAssist {
            // Limit the rack to a useful tire angle at speed. A progressive
            // response gives the thumbstick more precision near neutral.
            let gripAngle = atan(wheelbase * mu * gravity / max(1, speed * speed))
            let gain = 0.54 + 0.46 * abs(steeringInput)
            desiredSteer = min(maxSteer, gripAngle + 0.052) * steeringInput * gain
            if abs(desiredSteer) < abs(steerAngle) || desiredSteer * steerAngle < 0 {
                response = 22
            }
        }
        steerAngle += (desiredSteer - steerAngle) * (1 - exp(-dt * response))

        let corneringStiffnessF = 69000.0 + Double(handling) * 4100
        let corneringStiffnessR = 77000.0 + Double(handling) * 4300
        let forward = max(2.2, speed)
        let slipFront = steerAngle - atan2(lateralSpeed + frontArm * yawRate, forward)
        let slipRear = -atan2(lateralSpeed - rearArm * yawRate, forward)
        // Smoothly saturating slip curves avoid the unrealistic tire-force jump
        // of a hard sign change at the grip limit.
        let lateralBudgetF = sqrt(max(0, pow(mu * loadF, 2) - pow(cappedFrontLong, 2)))
        let lateralBudgetR = sqrt(max(0, pow(mu * loadR, 2) - pow(cappedRearLong, 2))) * (handbrake ? 0.23 : 1.0)
        let frontLateral = lateralBudgetF * tanh(corneringStiffnessF * slipFront / max(1, lateralBudgetF))
        let rearLateral = lateralBudgetR * tanh(corneringStiffnessR * slipRear / max(1, lateralBudgetR))

        let lateralAcceleration = (frontLateral + rearLateral) / mass - speed * yawRate
        let yawAcceleration = (frontArm * frontLateral - rearArm * rearLateral) / inertia
        lateralSpeed = clamp(lateralSpeed + lateralAcceleration * dt, -14, 14)
        yawRate += yawAcceleration * dt
        let physicalYawLimit = min(1.15, mu * gravity / max(speed, 8))
        yawRate = clamp(yawRate, -physicalYawLimit, physicalYawLimit)
        if steeringAssist {
            // Settle the remaining yaw and sideslip as the controls return
            // to center, independent of display rate. Never snap the heading.
            let neutral = 1 - abs(steeringInput)
            yawRate *= exp(-dt * 12 * neutral)
            lateralSpeed *= exp(-dt * 9 * neutral)
        }
        if brake > 0 && !handbrake {
            // Preserve steering, but suppress snap rotation on service braking.
            let neutralSteer = 1.0 - min(1.0, abs(steeringInput))
            yawRate *= exp(-dt * brake * (1.4 + 4.4 * neutralSteer))
            lateralSpeed *= exp(-dt * brake * (1.8 + 1.8 * neutralSteer))
        }
        if speed < 3.5 {
            lateralSpeed *= exp(-dt * (7 + brake * 4))
            yawRate *= exp(-dt * (6 + brake * 6))
        }
        if speed < 0.30 {
            yawRate = 0
            lateralSpeed = 0
        }
        if assist {
            // Optional electronic stability assist: gradually damp extremely
            // large slips while preserving driver input and tire dynamics.
            let sideslip = abs(atan2(lateralSpeed, max(1, speed)))
            if sideslip > 0.26 {
                lateralSpeed *= exp(-dt * 2.4)
                yawRate *= exp(-dt * 0.8)
            }
        }
        heading += yawRate * dt

        let fx = sin(heading), fz = -cos(heading)
        x += (fx * speed + cos(heading) * lateralSpeed) * dt
        z += (fz * speed + sin(heading) * lateralSpeed) * dt

        let hitWall = streetBounds && resolveWall(dt: dt, steer: steeringInput, throttle: throttle)
        let slipAngle = atan2(lateralSpeed, max(1, speed))
        let lateralG = clamp((frontLateral + rearLateral) / (mass * gravity), -1.7, 1.7)
        let targetRoll = clamp(-lateralG * 0.055, -0.066, 0.066)
        let targetPitch = clamp(-acceleration / gravity * 0.055, -0.08, 0.08)
        bodyRoll += (targetRoll - bodyRoll) * (1 - exp(-dt * 5.5))
        bodyPitch += (targetPitch - bodyPitch) * (1 - exp(-dt * 4.3))
        let grip = max(abs(frontLateral) / max(1, lateralBudgetF),
                       abs(rearLateral) / max(1, lateralBudgetR))
        return Frame(x: x, z: z, heading: heading, speed: speed,
                     steering: steerAngle, slipAngle: slipAngle,
                     roll: bodyRoll, pitch: bodyPitch, rpm: rpm,
                     gear: gear, lateralG: lateralG, gripUsage: clamp(grip, 0, 1), hitWall: hitWall)
    }

    // Reverse is a low-speed gear. Use the wheelbase and signed velocity
    // to follow the steering rack without running the forward transmission.
    private mutating func reverseStep(dt: Double, drive: Double, stop: Double,
                                      steer: Double, grip: Double, streetBounds: Bool) -> Frame {
        shiftTime = 0
        wallHeading = nil
        let traction = clamp(grip, 0.45, 1)
        let previous = speed
        let acceleration = drive > 0 ? -4.2 * traction * drive : (2.6 + 6.5 * stop) * traction
        speed = clamp(speed + acceleration * dt, -8, 0)
        gear = speed < 0 || drive > 0 ? -1 : 1
        rpm = max(875 + 420 * drive, -speed * 485)
        steerAngle += (0.53 * steer - steerAngle) * (1 - exp(-dt * 10))
        let limit = min(1.15, traction * gravity / max(1, -speed))
        yawRate = clamp(speed * tan(steerAngle) / wheelbase, -limit, limit)
        lateralSpeed = 0
        heading += yawRate * dt
        x += sin(heading) * speed * dt
        z -= cos(heading) * speed * dt
        let hitWall = streetBounds && resolveWall(dt: dt, steer: steer, throttle: 0)
        let lateralG = speed * yawRate / gravity
        let longitudinalG = dt > 0 ? (speed - previous) / (gravity * dt) : 0
        bodyRoll += (-lateralG * 0.055 - bodyRoll) * (1 - exp(-dt * 5.5))
        bodyPitch += (clamp(-longitudinalG * 0.055, -0.08, 0.08) - bodyPitch) * (1 - exp(-dt * 4.3))
        return Frame(x: x, z: z, heading: heading, speed: speed,
                     steering: steerAngle, slipAngle: 0, roll: bodyRoll, pitch: bodyPitch,
                     rpm: rpm, gear: gear, lateralG: lateralG,
                     gripUsage: min(1, hypot(lateralG, longitudinalG) / traction), hitWall: hitWall)
    }

    // Project onto the nearer of the two road strips. A sideswipe still
    // travels along the wall instead of losing both axes of movement.
    private mutating func resolveWall(dt: Double, steer: Double, throttle: Double) -> Bool {
        guard dt > 0 else { return false }
        let edge = 496.9999, halfWidth = 10.9
        let blockX = (x / 150).rounded() * 150, blockZ = (z / 150).rounded() * 150
        let dx = x - blockX, dz = z - blockZ
        let endDistance = edge - max(abs(x), abs(z))
        let sideDistance = halfWidth - min(abs(dx), abs(dz))
        let hit = endDistance < 0 || sideDistance < -1e-8
        let steering = abs(steer) > 0.08
        let backing = gear == -1 || reverseHold > 0
        if backing { wallHeading = nil }
        let stoppedTurn = !backing && speed < 0.3 && steering && min(endDistance, sideDistance) < 0.001
        let firstContact = hit && contactTime <= 0
        if hit || wallHeading != nil { contactTime = 0.25 }
        else { contactTime = max(0, contactTime - dt) }

        if hit || stoppedTurn {
            let atEnd = endDistance < 0.001
            let onX = atEnd ? abs(x) > abs(z) : abs(dx) < abs(dz)
            let side = onX ? (atEnd ? x : dx) : (atEnd ? z : dz)
            let normal = onX ? (side > 0 ? Double.pi / 2 : -.pi / 2) : (side > 0 ? .pi : 0)
            if sideDistance < 0 {
                if abs(dx) < abs(dz) { x = blockX + (dx > 0 ? halfWidth : -halfWidth) }
                else { z = blockZ + (dz > 0 ? halfWidth : -halfWidth) }
            }
            x = clamp(x, -edge, edge)
            z = clamp(z, -edge, edge)

            let angle = atan2(sin(heading - normal), cos(heading - normal))
            if backing {
                // The rear struck the wall. Stop the inward motion without
                // starting a forward auto-turn. Gas can pull straight away.
                let into = max(0, -cos(angle))
                speed *= 1 - into * into
                if speed > -0.1 { speed = 0 }
                return firstContact
            }
            if firstContact {
                // Shed normal speed once, without repeated damage while
                // waiting for the automatic gearbox to shift down.
                let into = max(0, cos(angle))
                speed *= 0.96 * (1 - into * into)
            }
            lateralSpeed = 0
            if wallHeading == nil && abs(angle) < .pi / 2 && (speed > 0.1 || throttle > 0 || steering) {
                // The driver picks a side on a nose-first impact. Otherwise
                // follow the existing tangent, or U-turn at a dead end.
                var turn = angle < -0.001 ? -1.0 : 1.0
                if abs(angle) < 0.46 && steering { turn = steer < 0 ? -1 : 1 }
                let exitAngle = atEnd ? Double.pi : .pi / 2 + 0.12
                wallHeading = heading - angle + turn * exitAngle
            }
        }

        // The normal tire model cannot steer from rest. Allow a bounded
        // turn out of contact, then let the tires take over immediately.
        if let goal = wallHeading, speed > 0.1 || throttle > 0 || steering {
            let delta = goal - heading
            heading += clamp(delta, -2.8 * dt, 2.8 * dt)
            yawRate = 0
            lateralSpeed = 0
            if abs(delta) <= 2.8 * dt { wallHeading = nil }
        }
        return firstContact
    }
}
