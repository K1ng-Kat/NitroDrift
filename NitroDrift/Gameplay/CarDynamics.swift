import Foundation

/// Rear-wheel-drive, single-track vehicle model, metres / seconds / kilograms.
/// This is a real force-based *approximation*, not an authoritative tire simulator.
/// The tire model includes front/rear slip, load transfer, grip saturation and
/// driveline RPM / shifts; the game advances it in small fixed substeps.
struct CarDynamics {
    var x = 0.0
    var z = 35.0
    var heading = 0.0
    var speed = 0.0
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
    }

    mutating func reset() { self = CarDynamics() }

    static let cityHalfLength = 495.0

    /// Corresponding lane and direction continue through the matching tunnel across the city.
    mutating func crossCitySeam() -> (x: Double, z: Double) {
        let edge = Self.cityHalfLength, length = 2*edge
        let dx = x > edge ? -length : x < -edge ? length : 0
        let dz = z > edge ? -length : z < -edge ? length : 0
        x += dx
        z += dz
        return (dx, dz)
    }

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
                       surfaceGrip: Double = 1.0) -> Frame {
        let dt = clamp(dt, 0, 1.0 / 45.0)
        let mass = 1390.0 + Double(carTier) * 95
        let inertia = mass * 1.85
        let cgHeight = 0.53
        let throttle = clamp(max(input.gas ? 1.0 : 0.0, input.analogThrottle), 0, 1)
        let brake = clamp(max(input.brake ? 1.0 : 0.0, input.analogBrake), 0, 1)
        let rawSteeringInput = clamp(Double((input.right ? 1 : 0) - (input.left ? 1 : 0))
                                     + input.touchSteering + input.analogSteering, -1, 1)
        // A soft center gives the thumb room for tiny corrections while the
        // outer range still reaches full lock quickly enough for hairpins.
        let steeringInput = rawSteeringInput == 0
            ? 0
            : copysign(pow(abs(rawSteeringInput), 0.82), rawSteeringInput)
        let handbrake = input.handbrake || input.gamepadHandbrake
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
        let cappedRearLong = clamp(rearLong, -mu * loadR, mu * loadR)
        let longitudinalForce = cappedFrontLong + cappedRearLong - aeroDrag
            - rollingResistance - engineBraking
        let acceleration = longitudinalForce / mass
        speed = max(0, speed + acceleration * dt)
        if throttle < 0.02 && speed < 0.22 { speed = 0 }

        // An arcade rack stays calm on a straight and remains responsive when
        // the player has to catch a corner at speed. The extra response keeps
        // touch steering from feeling like it is fighting the camera.
        let maxSteer = (0.64 - 0.25 * clamp(speed / 84, 0, 1))
            * (1 + Double(handling) * 0.013)
        let desiredSteer = maxSteer * steeringInput
        let rackResponse = handbrake ? 12.0 : 14.0
        steerAngle += (desiredSteer - steerAngle) * (1 - exp(-dt * rackResponse))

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
            // Optional electronic stability assist. A small yaw target makes
            // the car follow a thumb gesture immediately, while the physical
            // tire forces still provide the speed, grip and drift character.
            if !handbrake {
                let steerFraction = maxSteer > 0 ? steerAngle / maxSteer : 0
                let targetYaw = steerFraction * min(1.08, speed / 18.0)
                let yawBlend = (1 - exp(-dt * (4.8 + min(speed, 32) * 0.045))) * 0.58
                yawRate += (targetYaw - yawRate) * yawBlend
                let targetLateral = targetYaw * min(speed, 30) * 0.085
                let lateralBlend = (1 - exp(-dt * 3.0)) * 0.34
                lateralSpeed += (targetLateral - lateralSpeed) * lateralBlend
            }
            // Gradually damp extreme slips while preserving driver input and
            // tire dynamics. Handbrake remains deliberately playful.
            let sideslip = abs(atan2(lateralSpeed, max(1, speed)))
            if sideslip > 0.26 {
                lateralSpeed *= exp(-dt * (handbrake ? 1.2 : 3.0))
                yawRate *= exp(-dt * (handbrake ? 0.55 : 1.15))
            }
        }
        heading += yawRate * dt

        let fx = sin(heading), fz = -cos(heading)
        x += (fx * speed + cos(heading) * lateralSpeed) * dt
        z += (fz * speed + sin(heading) * lateralSpeed) * dt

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
                     gear: gear, lateralG: lateralG, gripUsage: clamp(grip, 0, 1))
    }
}
