import Foundation
import UIKit
import SceneKit

/// Procedural road-grid scene and an approachable arcade driving model.
/// All art is generated in code, so the first build needs no external assets.
final class DrivingWorld {
    let scene = SCNScene()
    #if DEBUG
    var holdingCaptureFrame = false
    func bridgeApproachObstructions() -> [String] {
        var obstacles = Set<String>()
        for root in scene.rootNode.childNodes {
            // All terrain is static. AI cars and the driver can move through the test line.
            guard root.name != "player-car", root.name != "traffic-vehicle" else { continue }
            for x: Float in [-2, 2] {
                let start = root.convertPosition(SCNVector3(x,1.55,22), from: scene.rootNode)
                let end = root.convertPosition(SCNVector3(x,1.55,-110), from: scene.rootNode)
                let options: [String:Any] = [SCNHitTestOption.backFaceCulling.rawValue: false,
                                             SCNHitTestOption.ignoreHiddenNodes.rawValue: true]
                if let hit = root.hitTestWithSegment(from: start, to: end, options: options).first {
                    obstacles.insert((root.name ?? "world") + "/" + (hit.node.name ?? "mesh"))
                }
            }
        }
        return obstacles.sorted()
    }
    private(set) var capturedDrivingTime = 0.0
    #endif
    var activeWheelPivots: Int { wheelNodes.count }
    var authoredBlocksLoaded: Bool { usingAuthoredCity }
    var residentRoads: Int { roadSurfaces.activeCount }
    var hasStreamableRoads: Bool { roadSurfaces.available }
    private lazy var roadSurfaces = RoadSurfaceStream(scene: scene)
    private lazy var streets = StreetSystems(scene: scene)
    private lazy var tireTrails = TireTrails(scene: scene)
    private let tireSpray = TireSpray()
    private lazy var weatherFX = StreetWeather(scene: scene)
    var rendersWaterMask = false
    private var displayedMask = false
    private var displayedWeather: StreetWeatherMode = .dry
    private var asphaltMaterials: [SCNMaterial] = []

    private let car = SCNNode()
    private let vehicleVisual = SCNNode()
    private let camera = SCNNode()
    private var paintMaterial = SCNMaterial()
    private var nitroFlames: [SCNNode] = []
    private var bodyMaterials: [SCNMaterial] = []
    private var brakeLights: [SCNMaterial] = []
    private var wheelNodes: [SCNNode] = []
    private let rivalGhost = SCNNode()
    private let stuntRival = SCNNode()
    private var stuntRivalFlames: [SCNNode] = []

    private var dynamics = CarDynamics()
    private var positionX = 0.0
    private var positionZ = 35.0
    private var heading = 0.0
    private var velocity = 0.0
    private var currentNitro = 100.0
    private var boostNeedsRelease = false
    private var stuntJumpUsed = false
    private var airborneHeight = 0.0
    private var airborneVelocity = 0.0
    private var elapsed = 0.0
    private var hudElapsed = 0.0
    private var driftElapsed = 0.0
    private var lastResetToken = -1
    private var lastPhase: GamePhase = .menu
    private var displayedPaint: CarPaint = .electricBlue
    private var displayedStyle: CarStyle = .street
    private var cameraLookTarget = SCNVector3(0, 1.1, 28)
    private var cameraAnchor: SCNVector3?
    private var impactShake = 0.0
    private var currentQuality: GraphicsQuality?
    private var directionalLight: SCNLight?
    private let streetLampLights = SCNNode()
    private lazy var lampMesh = makeStreetLampMesh()
    private var ambientLight: SCNLight?
    private var nitroLight: SCNLight?
    private var sunFlareNode: SCNNode?
    private var displayedTimeOfDay: StreetTimeOfDay?
    private var usingAuthoredCity = false
    private let cinematicDetails = SCNNode()
    private var cinematicFixtures: [SCNNode] = []

    init() {
        scene.rootNode.addChildNode(streetLampLights)
        createEnvironment()
        cinematicDetails.name = "cinematic-streetscape"
        scene.rootNode.addChildNode(cinematicDetails)
        buildCinematicDetails()
        createCar()
        createStuntRival()
        createCamera()
        makeGhost()
        _ = streets
        _ = tireTrails
        _ = weatherFX
        resetCar()
    }

    func advance(_ dt: TimeInterval, session: GameSession) {
        let delta = min(1.0 / 20.0, max(0.0, dt))
        elapsed += delta

        if currentQuality != session.graphicsQuality || displayedWeather != session.weather || displayedMask != rendersWaterMask {
            displayedMask = rendersWaterMask
            currentQuality = session.graphicsQuality
            displayedWeather = session.weather
            configureGraphics(session.graphicsQuality)
            let wet = session.weather == .rain
            weatherFX.configure(wet: wet, quality: session.graphicsQuality, mask: rendersWaterMask)
            for asphalt in asphaltMaterials {
                asphalt.roughness.contents = wet ? 0.18 : CityVisuals.roadRoughness()
            }
            // Water and wet asphalt remain mostly nonmetallic; the reflected
            // surroundings come from the road mirror and environment.
            for asphalt in asphaltMaterials { asphalt.metalness.contents = wet ? 0.02 : 0.03 }
            for asphalt in asphaltMaterials {
                asphalt.normal.contents = wet ? CityVisuals.rainNormalMap() : CityVisuals.roadNormalMap()
            }
            for asphalt in asphaltMaterials { asphalt.normal.intensity = wet ? 0.44 : 0.45 }
            scene.fogStartDistance = wet ? 100 : 150
            scene.fogEndDistance = wet ? 390 : 780
        }
        if displayedTimeOfDay != session.timeOfDay {
            configureTimeOfDay(session.timeOfDay)
        }
        roadSurfaces.update(x: positionX, z: positionZ, quality: session.graphicsQuality, raining: session.weather == .rain)
        weatherFX.update(x: positionX, z: positionZ)

        if lastResetToken != session.resetToken {
            lastResetToken = session.resetToken
            resetCar()
            streets.reset(mode: session.mode, session: session)
        }

        if lastPhase != session.phase {
            lastPhase = session.phase
            session.input.clear()
        }

        if displayedPaint != session.paint {
            displayedPaint = session.paint
            paintMaterial.diffuse.contents = session.paint.color
            VehicleAssetLoader.repaint(bodyMaterials, style: displayedStyle, finish: session.paint)
        }

        if displayedStyle != session.carStyle {
            displayedStyle = session.carStyle
            installCarGeometry(style: session.carStyle)
        }

        #if DEBUG
        if holdingCaptureFrame { updateCamera(delta, session: session); return }
        #endif
        if session.phase == .driving && !session.isPaused {
            #if DEBUG
            capturedDrivingTime += delta
            #endif
            simulate(delta, session: session)
        } else {
            if session.isBoosting { session.isBoosting = false }
            nitroFlames.forEach { $0.isHidden = true }
            nitroLight?.intensity = 0
            tireSpray.update(wet: false, speed: 0, quality: session.graphicsQuality)
        }

        if session.mode == .online && session.phase == .driving && OnlineRacing.shared.connected,
           let rival = OnlineRacing.shared.remoteState {
            rivalGhost.isHidden = false
            rivalGhost.position = SCNVector3(Float(rival.x), 0.05, Float(rival.z))
            rivalGhost.eulerAngles.y = Float(-rival.heading)
        } else {
            rivalGhost.isHidden = true
        }
        updateStuntRival(session: session)
        updateCamera(delta, session: session)
    }

    private func configureTimeOfDay(_ mode: StreetTimeOfDay) {
        displayedTimeOfDay = mode
        streetLampLights.isHidden = mode == .day
        AuthoredCity.setLighting(mode)
        let sky = CityVisuals.sky(mode)
        scene.background.contents = CityVisuals.background(mode)
        sunFlareNode?.isHidden = mode != .day
        if mode == .night {
            scene.lightingEnvironment.contents = CityVisuals.urbanLightingProbe() ?? sky
        } else if let probe = Bundle.main.url(forResource: mode == .day ? "plaza-day" : "overpass-sunset",
                                               withExtension: "hdr", subdirectory: "Assets.scnassets/Environment") {
            scene.lightingEnvironment.contents = probe
        } else {
            scene.lightingEnvironment.contents = sky
        }
        switch mode {
        case .day:
            ambientLight?.intensity = 340
            ambientLight?.color = UIColor(red: 0.70, green: 0.84, blue: 1, alpha: 1)
            directionalLight?.intensity = 1480
            directionalLight?.color = UIColor(red: 1, green: 0.92, blue: 0.78, alpha: 1)
            scene.lightingEnvironment.intensity = 1.06
            scene.fogColor = UIColor(red: 0.49, green: 0.65, blue: 0.77, alpha: 1)
            camera.camera?.exposureOffset = -0.46
        case .sunset:
            ambientLight?.intensity = 720
            ambientLight?.color = UIColor(red: 0.81, green: 0.70, blue: 0.78, alpha: 1)
            directionalLight?.intensity = 2380
            directionalLight?.color = UIColor(red: 1, green: 0.69, blue: 0.43, alpha: 1)
            scene.lightingEnvironment.intensity = 0.90
            scene.fogColor = UIColor(red: 0.38, green: 0.31, blue: 0.35, alpha: 1)
            camera.camera?.exposureOffset = 0.0
        case .night:
            ambientLight?.intensity = 480
            ambientLight?.color = UIColor(red: 0.53, green: 0.65, blue: 1, alpha: 1)
            directionalLight?.intensity = 1070
            directionalLight?.color = UIColor(red: 0.70, green: 0.79, blue: 0.98, alpha: 1)
            scene.lightingEnvironment.intensity = 1.25
            scene.fogColor = UIColor(red: 0.02, green: 0.03, blue: 0.065, alpha: 1)
            camera.camera?.exposureOffset = -0.50
        }
        // Windows are no longer fully lit at noon; night façades become alive.
        let emission: CGFloat = mode == .day ? 0.08 : mode == .sunset ? 0.22 : 0.55
        if !usingAuthoredCity {
            for style in CityArchitecture.presets { style.walls.emission.intensity = emission }
        }
    }

    private func configureGraphics(_ quality: GraphicsQuality) {
        currentQuality = quality
        let cinematic = quality != .balanced
        let ultra = quality == .ultra
        camera.camera?.wantsHDR = cinematic
        camera.camera?.bloomIntensity = ultra ? 0.26 : cinematic ? 0.16 : 0
        camera.camera?.motionBlurIntensity = UIAccessibility.isReduceMotionEnabled ? 0 : ultra ? 0.16 : cinematic ? 0.08 : 0
        camera.camera?.vignettingIntensity = cinematic ? 0.26 : 0
        camera.camera?.screenSpaceAmbientOcclusionIntensity = ultra ? 0.58 : cinematic ? 0.40 : 0
        directionalLight?.castsShadow = cinematic
        directionalLight?.shadowSampleCount = ultra ? 8 : cinematic ? 4 : 1
        directionalLight?.shadowMapSize = ultra
            ? CGSize(width: 2048, height: 2048)
            : cinematic ? CGSize(width: 1024, height: 1024)
                        : CGSize(width: 512, height: 512)
        directionalLight?.shadowRadius = cinematic ? 2.5 : 0.5
        directionalLight?.shadowColor = UIColor.black.withAlphaComponent(0.56)
        directionalLight?.orthographicScale = 120
        directionalLight?.zFar = 260
        cinematicDetails.isHidden = quality == .balanced
        for fixture in cinematicFixtures { fixture.isHidden = !ultra }
    }

    private func resetCar() {
        cameraAnchor = nil
        dynamics.reset()
        positionX = dynamics.x
        positionZ = dynamics.z
        heading = dynamics.heading
        velocity = 0
        currentNitro = 100
        boostNeedsRelease = false
        stuntJumpUsed = false
        airborneHeight = 0
        airborneVelocity = 0
        driftElapsed = 0
        tireTrails.reset()
        car.position = SCNVector3(0, 0, 35)
        car.eulerAngles = SCNVector3Zero
        vehicleVisual.eulerAngles = SCNVector3Zero
        if let shadow = car.childNode(withName: "ground-contact", recursively: false) {
            shadow.position.y = 0.115
            shadow.opacity = 1
        }
    }

    private func simulate(_ dt: Double, session: GameSession) {
        var input = session.input
        // Asphalt-inspired simplified layout: steering/brake/drift/nitro
        // with automatic forward throttle. Braking ALWAYS overrides auto gas.
        if session.easyDrive && !input.brake && input.analogBrake < 0.05 &&
           !input.handbrake && !input.gamepadHandbrake {
            input.gas = true
        }
        session.input.boostPulse = max(0, input.boostPulse - dt)
        if input.brake || input.analogBrake > 0.1 { session.input.boostPulse = 0 }
        let wantsBoost = input.nitro || input.gamepadNitro || session.input.boostPulse > 0
        if !wantsBoost { boostNeedsRelease = false }
        if wantsBoost && currentNitro <= 0.4 { boostNeedsRelease = true }
        let canNitro = wantsBoost && !boostNeedsRelease && !input.brake && input.analogBrake < 0.1
            && (input.gas || input.analogThrottle > 0.15) && currentNitro > 0.4 && velocity > 2
        if canNitro != session.isBoosting {
            session.isBoosting = canNitro
            if canNitro { session.feedback(.light) }
        }
        let meterDrain = max(12, 23 - Double(session.nitroLevel) * 1.8)
        currentNitro = min(100, max(0, currentNitro + (canNitro ? -meterDrain : 6.5) * dt))

        // Integrate at fixed substeps for predictable driving at 30–120 fps.
        let count = max(1, Int(ceil(dt / (1.0 / 90.0))))
        let substep = dt / Double(count)
        var frame = dynamics.step(dt: 0, input: input, engine: session.engineLevel,
                                  handling: session.handlingLevel, brakes: session.brakeLevel,
                                  carTier: session.carStyle.rawValue,
                                  assist: session.handlingAssist, boosting: canNitro,
                                  surfaceGrip: session.weather == .rain ? 0.73 : 1.0)
        let previousX = dynamics.x, previousZ = dynamics.z
        for _ in 0..<count {
            frame = dynamics.step(dt: substep, input: input, engine: session.engineLevel,
                                  handling: session.handlingLevel, brakes: session.brakeLevel,
                                  carTier: session.carStyle.rawValue,
                                  assist: session.handlingAssist, boosting: canNitro,
                                  surfaceGrip: session.weather == .rain ? 0.73 : 1.0)
        }
        let roadX = abs(dynamics.x - (dynamics.x / 150.0).rounded() * 150.0)
        let roadZ = abs(dynamics.z - (dynamics.z / 150.0).rounded() * 150.0)
        if roadX > 10.9 && roadZ > 10.9 {
            // Soft collision with the curb/building perimeter. Keep heading
            // intact but do not teleport or propel through solid blocks.
            dynamics.x = previousX
            dynamics.z = previousZ
            dynamics.impact(strength: 0.60)
            session.damage = min(100, session.damage + 0.08)
        }

        // Opposite portals have identical geometry at the seam, 37 m inside each tunnel.
        let seam = dynamics.crossCitySeam()
        if seam.x != 0 || seam.z != 0 {
            let dx = Float(seam.x), dz = Float(seam.z)
            camera.position.x += dx
            camera.position.z += dz
            cameraLookTarget.x += dx
            cameraLookTarget.z += dz
            cameraAnchor?.x += dx
            cameraAnchor?.z += dz
        }

        positionX = dynamics.x
        positionZ = dynamics.z
        heading = dynamics.heading
        velocity = max(0, dynamics.speed)

        // The first bridge approach has a small authored launch beat. It is
        // deliberately time-boxed so the player gets the cinematic jump,
        // then returns to normal road contact before the next intersection.
        if !stuntJumpUsed, positionZ < 31, positionZ > -80, velocity > 6.2 {
            stuntJumpUsed = true
            airborneVelocity = 6.6
        }
        if airborneHeight > 0 || airborneVelocity > 0 {
            airborneHeight += airborneVelocity * dt
            airborneVelocity -= 14.0 * dt
            if airborneHeight <= 0 {
                airborneHeight = 0
                airborneVelocity = 0
            }
        }
        tireSpray.update(wet: session.weather == .rain, speed: velocity,
                         quality: session.graphicsQuality)

        let impact = streets.advance(dt, x: positionX, z: positionZ, speed: velocity, session: session)
        if impact > 0 {
            impactShake = min(1, impactShake + impact)
            dynamics.impact(strength: impact)
            velocity = dynamics.speed
        }

        car.position = SCNVector3(Float(positionX), Float(0.012 + airborneHeight), Float(positionZ))
        // Heading belongs to the world-facing root, not the rolling body.
        // Decoupling them prevents apparent sideways turns and tilt.
        car.eulerAngles = SCNVector3(0, Float(-heading), 0)
        vehicleVisual.eulerAngles = SCNVector3(
            Float(frame.pitch - airborneHeight * 0.08),
            0,
            Float(frame.roll + (airborneHeight > 0 ? sin(elapsed * 8) * 0.06 : 0)))
        if let shadow = car.childNode(withName: "ground-contact", recursively: false) {
            shadow.position.y = Float(0.115 - airborneHeight)
            shadow.opacity = CGFloat(max(0.22, 1 - airborneHeight * 0.35))
        }

        for (index, wheel) in wheelNodes.enumerated() {
            // The wheels are physically oriented on the X axis.
            wheel.childNode(withName: "roll", recursively: false)?.eulerAngles.x -= Float(velocity * dt / (bodyMaterials.isEmpty ? 0.49 : 0.35))
            if index < 2 { wheel.eulerAngles.y = Float(frame.steering * 0.90) }
        }

        let braking = input.brake || input.analogBrake > 0.1
        for lamp in brakeLights { lamp.emission.intensity = braking ? 3.5 : 1.4 }

        let cinematicJump = airborneHeight > 0.02
        for (index, flame) in nitroFlames.enumerated() {
            flame.isHidden = !(canNitro || cinematicJump)
            if canNitro || cinematicJump {
                let length = cinematicJump && !canNitro ? 1.22 : 0.85
                flame.scale = SCNVector3(
                    1,
                    Float(length + 0.17 * sin(elapsed * 27 + Double(index))),
                    1)
            }
        }
        if let nitroLight {
            nitroLight.intensity = canNitro
                ? (session.graphicsQuality == .ultra ? 780 : 460)
                : cinematicJump ? 220 : 0
        }

        let slip = abs(frame.slipAngle)
        tireTrails.update(dt: dt, x: positionX, z: positionZ, heading: heading,
                          speed: velocity, slip: frame.slipAngle, yaw: dynamics.yawRate)
        driftElapsed += dt
        if velocity > 13 && slip > 0.075 && driftElapsed > 0.25 {
            let score = Int(velocity * min(0.4, slip) * 1.8)
            session.addDrift(points: max(2, score))
            driftElapsed = 0
        }

        if session.mode == .online {
            OnlineRacing.shared.sendPosition(x: positionX, z: positionZ, heading: heading,
                                             speed: velocity, checkpoint: session.raceCheckpoint, dt: dt)
        }
        session.updateSprint(delta: dt, meters: velocity * dt)

        hudElapsed += dt
        if hudElapsed >= 0.085 {
            session.playerX = positionX
            session.playerZ = positionZ
            session.playerHeading = heading
            if session.mode == .circuit || session.mode == .online {
                let index = min(session.raceCheckpoint, StreetSystems.checkpoints.count - 1)
                let gate = StreetSystems.checkpoints[index]
                let dx = gate.0 - positionX
                let dz = gate.1 - positionZ
                session.nextGateDistance = Int(hypot(dx, dz))
                let difference = atan2(dx, -dz) - heading
                let relative = atan2(sin(difference), cos(difference))
                session.nextGateDirection = relative > 0.45 ? "↗" : relative < -0.45 ? "↖" : "↑"
            }
            session.speedKPH = Int((velocity * 3.6).rounded())
            session.nitro = currentNitro
            session.gear = frame.gear
            session.engineRPM = Int(frame.rpm)
            session.lateralG = frame.lateralG
            session.tireGrip = frame.gripUsage
            hudElapsed = 0
        }
    }

    private func updateCamera(_ dt: Double, session: GameSession) {
        var desiredX: Double
        var desiredY: Double
        var desiredZ: Double
        var targetX = positionX
        var targetY = 1.1
        var targetZ = positionZ

        if session.phase == .driving {
            let forwardX = sin(heading)
            let forwardZ = -cos(heading)
            switch session.cameraMode {
            case 1: // hood
                desiredX = positionX + forwardX * 1.15
                desiredY = 1.45
                desiredZ = positionZ + forwardZ * 1.15
                targetX += forwardX * 22
                targetY = 1.45
                targetZ += forwardZ * 22
            case 2: // aerial
                desiredX = positionX - forwardX * 11
                desiredY = 15.0
                desiredZ = positionZ - forwardZ * 11
                targetX += forwardX * 9
                targetZ += forwardZ * 9
            default: // chase
                // Close, centered chase framing keeps the car visually present
                // like a premium mobile racer instead of leaving it tiny at
                // the bottom of a wide procedural map.
                let trailingDistance = 6.65 + min(0.60, velocity * 0.012)
                desiredX = positionX - forwardX * trailingDistance
                desiredY = 2.46 + min(0.28, velocity * 0.006)
                desiredZ = positionZ - forwardZ * trailingDistance
                targetX += forwardX * 16.5
                targetY = 1.28
                targetZ += forwardZ * 16.5
                let anticipate = max(-2.8, min(2.8, dynamics.yawRate * 2.2))
                targetX += cos(heading) * anticipate
                targetZ += sin(heading) * anticipate
            }
        } else {
            // Cinematic orbit for the home screen and garage.
            let radius = session.phase == .garage ? 8.0 : 11.0
            // Keep a rear three-quarter hero angle. Orbiting through full
            // profile made the car seem permanently sideways on the menu.
            let angle = (session.phase == .garage ? -0.39 : 0.34)
                + sin(elapsed * 0.20) * 0.11
            desiredX = positionX + sin(angle) * radius
            desiredY = session.phase == .garage ? 3.0 : 4.1
            desiredZ = positionZ + cos(angle) * radius
            targetY = 0.95
        }

        // Narrow enough for readable corners, wider with speed for depth cues.
        let boosting = session.isBoosting && !UIAccessibility.isReduceMotionEnabled
        let boostFOV = boosting && velocity > 2 ? 6.0 : 0.0
        let desiredFOV = session.phase == .driving
            ? 57.0 + min(7.0, velocity * 0.14) + boostFOV : 58.0
        let oldFOV = Double(camera.camera?.fieldOfView ?? 68.0)
        camera.camera?.fieldOfView = CGFloat(oldFOV + (desiredFOV - oldFOV) * min(1, dt * 3.4))

        impactShake *= exp(-dt * 10.0)
        if session.phase == .driving {
            desiredY += sin(elapsed * 47) * impactShake * 0.17
            if boosting {
                desiredY += sin(elapsed * 42) * 0.018
            }
        }
        let anchor = SCNVector3(Float(positionX), 0, Float(positionZ))
        if session.phase == .driving {
            if let previous = cameraAnchor {
                // Smooth yaw and suspension in car space. Following world-space
                // translation with a spring makes the car shrink at race speed.
                let dx = anchor.x - previous.x, dz = anchor.z - previous.z
                camera.position.x += dx
                camera.position.z += dz
                cameraLookTarget.x += dx
                cameraLookTarget.z += dz
            } else {
                camera.position = SCNVector3(Float(desiredX), Float(desiredY), Float(desiredZ))
                cameraLookTarget = SCNVector3(Float(targetX), Float(targetY), Float(targetZ))
            }
            cameraAnchor = anchor
        } else {
            cameraAnchor = nil
        }
        let targetLerp = Float(1 - exp(-dt * 7))
        cameraLookTarget.x += (Float(targetX) - cameraLookTarget.x) * targetLerp
        cameraLookTarget.y += (Float(targetY) - cameraLookTarget.y) * targetLerp
        cameraLookTarget.z += (Float(targetZ) - cameraLookTarget.z) * targetLerp
        let lerp = Float(1 - exp(-dt * 8.5))
        camera.position = SCNVector3(
            camera.position.x + (Float(desiredX) - camera.position.x) * lerp,
            camera.position.y + (Float(desiredY) - camera.position.y) * lerp,
            camera.position.z + (Float(desiredZ) - camera.position.z) * lerp
        )
        camera.look(at: cameraLookTarget)
        if session.phase == .driving && session.cameraMode == 0 {
            let roll = max(-0.032, min(0.032, dynamics.yawRate * 0.035))
            camera.eulerAngles.z = Float(roll)
        } else {
            camera.eulerAngles.z = 0
        }
    }

    private func updateStuntRival(session: GameSession) {
        guard session.phase == .driving, currentQuality != .balanced else {
            stuntRival.isHidden = true
            return
        }
        stuntRival.isHidden = false
        let forwardX = sin(heading)
        let forwardZ = -cos(heading)
        let rightX = cos(heading)
        let rightZ = sin(heading)
        let phase = elapsed * 1.45
        let lift = 2.72 + sin(phase) * 0.52
        let side = 3.8 + sin(phase * 0.63) * 0.35
        stuntRival.position = SCNVector3(
            Float(positionX + forwardX * 27.0 + rightX * side),
            Float(lift),
            Float(positionZ + forwardZ * 27.0 + rightZ * side))
        stuntRival.eulerAngles = SCNVector3(
            Float(-0.10 + sin(phase * 1.2) * 0.035),
            Float(-heading),
            Float(0.12 + sin(phase) * 0.08))
        for (index, flame) in stuntRivalFlames.enumerated() {
            flame.isHidden = false
            let pulse = 0.82 + 0.18 * sin(phase * 9 + Double(index))
            flame.scale = SCNVector3(Float(pulse), Float(pulse), Float(pulse))
        }
    }

    private func createEnvironment() {
        // Lighting and backdrop are configured from the selected time of day.
        // No persistent night-only darkness when selecting Daylight / Sunset.
        let skyTexture = CityVisuals.sky(.sunset)
        scene.background.contents = skyTexture
        scene.lightingEnvironment.contents = skyTexture
        scene.lightingEnvironment.intensity = 1.18
        scene.fogColor = UIColor(red: 0.34, green: 0.48, blue: 0.60, alpha: 1)
        scene.fogStartDistance = 185
        scene.fogEndDistance = 860

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 390
        ambientLight = ambient
        ambient.color = UIColor(red: 0.62, green: 0.76, blue: 1, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let moon = SCNLight()
        moon.type = .directional
        moon.intensity = 1180
        directionalLight = moon
        moon.color = UIColor(red: 0.75, green: 0.84, blue: 1, alpha: 1)
        let moonNode = SCNNode()
        moonNode.light = moon
        moonNode.eulerAngles = SCNVector3(-0.95, -0.5, -0.3)
        scene.rootNode.addChildNode(moonNode)

        let ground = SCNFloor()
        // Reflection lives on the small wet-road patch; keep the infinite
        // terrain from paying for a second planar reflection pass.
        ground.reflectivity = 0
        ground.firstMaterial = material(UIColor(red: 0.034, green: 0.043, blue: 0.071, alpha: 1), roughness: 0.85)
        let groundNode = SCNNode(geometry: ground)
        groundNode.position.y = -0.08
        scene.rootNode.addChildNode(groundNode)

        let asphaltNS = CityVisuals.roadMaterial()
        let asphaltEW = CityVisuals.roadMaterial(horizontal: true)
        asphaltMaterials = [asphaltNS, asphaltEW]
        let roadLines = material(UIColor(red: 0.94, green: 0.95, blue: 0.91, alpha: 1), roughness: 0.64)
        let centerLines = material(UIColor(red: 0.98, green: 0.73, blue: 0.18, alpha: 1), roughness: 0.58)

        for coordinate in stride(from: -450, through: 450, by: 150) {
            addBox(width: 24, height: 0.08, length: 1040,
                   at: SCNVector3(Float(coordinate), 0.025, 0), material: asphaltNS)
            addBox(width: 1040, height: 0.08, length: 24,
                   at: SCNVector3(0, 0.03, Float(coordinate)), material: asphaltEW)

        }
        buildUnderpasses()
        RoadMarkings.install(in: scene, white: roadLines, yellow: centerLines)

        // Raised sidewalks along blocks, leaving intersections open.
        let concrete = material(UIColor(red: 0.15, green: 0.16, blue: 0.19, alpha: 1), roughness: 0.89)
        let curb = material(UIColor(red: 0.32, green: 0.34, blue: 0.38, alpha: 1), roughness: 0.77)
        for road in stride(from: -450, through: 450, by: 150) {
            let group = SCNNode()
            for segment in stride(from: -375, through: 375, by: 150) {
                for side in [-1.0, 1.0] {
                    let edge = Double(road) + side * 13.25
                    addBox(width: 2.0, height: 0.21, length: 125,
                           at: SCNVector3(Float(edge), 0.065, Float(segment)),
                           material: concrete, parent: group)
                    addBox(width: 0.19, height: 0.30, length: 125,
                           at: SCNVector3(Float(Double(road) + side * 12.05), 0.09, Float(segment)),
                           material: curb, parent: group)
                    addBox(width: 125, height: 0.21, length: 2.0,
                           at: SCNVector3(Float(segment), 0.066, Float(edge)),
                           material: concrete, parent: group)
                    addBox(width: 125, height: 0.30, length: 0.19,
                           at: SCNVector3(Float(segment), 0.09, Float(Double(road) + side * 12.05)),
                           material: curb, parent: group)
                }
            }
            scene.rootNode.addChildNode(group.flattenedClone())
        }

        var seed: UInt64 = 0xDA71F7
        func random(_ maximum: Int) -> Int {
            seed = 2862933555777941757 &* seed &+ 3037000493
            return Int((seed >> 33) % UInt64(max(1, maximum)))
        }

        let concreteTrim = material(UIColor(red: 0.12, green: 0.14, blue: 0.16, alpha: 1), roughness: 0.48)
        let entryGlass = material(UIColor(red: 0.045, green: 0.10, blue: 0.15, alpha: 1), roughness: 0.10)
        entryGlass.metalness.contents = 0.22
        let warmLight = glowMaterial(UIColor(red: 1.0, green: 0.74, blue: 0.43, alpha: 1), intensity: 0.85)

        // Install the authored tile BEFORE procedural construction, so it truly replaces it.
        usingAuthoredCity = AuthoredCity.install(in: scene)

        for xCell in [-375.0, -225, -75, 75, 225, 375] {
            for zCell in [-375.0, -225, -75, 75, 225, 375] {
                for offsetX in [-26.0, 26.0] {
                    for offsetZ in [-26.0, 26.0] {
                        let x = xCell + offsetX
                        let z = zCell + offsetZ
                        let width = Double(30 + random(12))
                        let depth = Double(29 + random(12))
                        let height = Double(22 + random(66))
                        let style = random(6)
                        if usingAuthoredCity { continue }
                        let building = CityArchitecture.building(
                            width: CGFloat(width), height: CGFloat(height),
                            depth: CGFloat(depth), index: style)
                        building.position = SCNVector3(Float(x), Float(height / 2), Float(z))
                        scene.rootNode.addChildNode(building)

                        // Ground-floor glass frontage, with believable
                        // night-lit interiors instead of vertical neon tubes.
                        let entranceSide = (x > 0 ? -1.0 : 1.0)
                        addBox(width: width - 3.2, height: 4.0, length: 0.13,
                               at: SCNVector3(Float(x), 2.2,
                                              Float(z + entranceSide * (depth / 2 + 0.07))),
                               material: entryGlass)
                        addBox(width: width - 3.8, height: 0.17, length: 0.14,
                               at: SCNVector3(Float(x), 4.23,
                                              Float(z + entranceSide * (depth / 2 + 0.15))),
                               material: warmLight)
                        // Perimeter parapet and occasional building services.
                        addBox(width: width - 0.4, height: 0.46, length: depth - 0.4,
                               at: SCNVector3(Float(x), Float(height + 0.22), Float(z)),
                               material: concreteTrim)
                        if random(3) == 0 {
                            addBox(width: 5.4, height: 2.0, length: 5.9,
                                   at: SCNVector3(Float(x + 3), Float(height + 1.3),
                                                  Float(z - 3.8)), material: concreteTrim)
                        }
                        // Narrow architectural fins emphasize realistic scale
                        // without painting every edge neon cyan and magenta.
                        if random(4) == 0 {
                            let accent = CityArchitecture.presets[style].accent
                            addBox(width: width * 0.25, height: 0.11, length: 0.18,
                                   at: SCNVector3(Float(x), Float(height * 0.57),
                                                  Float(z + entranceSide * (depth / 2 + 0.10))),
                                   material: accent)
                        }
                    }
                }
            }
        }

        // Author-supplied CityBlock.usdz replaces blocky building silhouettes
        // without touching the collision grid or the mobile driving controls.

        // Foreground foliage and planters add depth, scale and silhouettes.
        let trunks = material(UIColor(red: 0.23, green: 0.17, blue: 0.13, alpha: 1), roughness: 0.95)
        let leafMat = material(UIColor(red: 0.10, green: 0.17, blue: 0.12, alpha: 1), roughness: 0.93)
        for road in [-300.0, -150, 0, 150, 300] {
            for segment in [-375.0, -225, -75, 75, 225, 375] {
                if random(3) == 0 { continue }
                let trunk = SCNNode(geometry: SCNCylinder(radius: 0.22, height: 5.1))
                trunk.geometry?.firstMaterial = trunks
                trunk.position = SCNVector3(Float(road + 15.6), 2.6, Float(segment))
                scene.rootNode.addChildNode(trunk)
                let canopy = SCNNode(geometry: SCNSphere(radius: CGFloat(2.1 + Double(random(6)) * 0.15)))
                canopy.geometry?.firstMaterial = leafMat
                canopy.scale = SCNVector3(0.93, 1.35, 0.93)
                canopy.position = SCNVector3(Float(road + 15.6), 6.5, Float(segment))
                canopy.castsShadow = true
                scene.rootNode.addChildNode(canopy)
            }
        }

        addDistrictSign("NITRO", x: -54, y: 31, z: -47, color: .cyan)
        addDistrictSign("MIDTOWN", x: 95, y: 37, z: -190,
                        color: UIColor(red: 0.99, green: 0.28, blue: 0.56, alpha: 1))
        addDistrictSign("RACING", x: -205, y: 48, z: 102,
                        color: UIColor(red: 0.32, green: 0.78, blue: 1, alpha: 1))

        for x in [-450, -300, -150, 0, 150, 300, 450] {
            for z in [-450, -300, -150, 0, 150, 300, 450] {
                addStreetLight(x: Double(x) + 14.5, z: Double(z) + 14.5)
                addStreetLight(x: Double(x) - 14.5, z: Double(z) - 14.5)
            }
        }

    }

    private func addDistrictSign(_ title: String, x: Float, y: Float, z: Float, color: UIColor) {
        let geometry = SCNText(string: title, extrusionDepth: 0.12)
        geometry.font = UIFont.systemFont(ofSize: 7, weight: .black)
        geometry.flatness = 0.30
        geometry.firstMaterial = glowMaterial(color, intensity: 2.0)
        let sign = SCNNode(geometry: geometry)
        sign.position = SCNVector3(x,y,z)
        sign.scale = SCNVector3(0.8,0.8,0.8)
        scene.rootNode.addChildNode(sign)
    }

    private func makeStreetLampMesh() -> SCNNode {
        let group = SCNNode()
        let steel = material(UIColor(red: 0.25, green: 0.27, blue: 0.28, alpha: 1), roughness: 0.38)
        steel.metalness.contents = 0.75
        let steelFrame = SCNNode(geometry: SCNCylinder(radius: 0.11, height: 7.6))
        steelFrame.geometry?.firstMaterial = steel
        steelFrame.position = SCNVector3(0, 3.8, 0)
        group.addChildNode(steelFrame)

        // Road-facing arm and downlight give a recognizable lamp silhouette.
        let arm = SCNNode(geometry: SCNBox(width: 0.16, height: 0.11,
                                           length: 2.6, chamferRadius: 0.035))
        arm.geometry?.firstMaterial = steel
        arm.position = SCNVector3(0, 7.52, -1.20)
        group.addChildNode(arm)

        let housing = SCNNode(geometry: SCNBox(width: 0.66, height: 0.20,
                                               length: 0.90, chamferRadius: 0.09))
        housing.geometry?.firstMaterial = steel
        housing.position = SCNVector3(0, 7.42, -2.52)
        group.addChildNode(housing)

        let diffuser = SCNNode(geometry: SCNBox(width: 0.56, height: 0.036,
                                                length: 0.72, chamferRadius: 0.025))
        diffuser.geometry?.firstMaterial = glowMaterial(
            UIColor(red: 1.0, green: 0.84, blue: 0.60, alpha: 1), intensity: 1.65)
        diffuser.position = SCNVector3(0, 7.29, -2.52)
        group.addChildNode(diffuser)

        return group.flattenedClone()
    }

    private func addStreetLight(x: Double, z: Double) {
        let node = lampMesh.clone()
        node.position = SCNVector3(Float(x),0,Float(z))
        scene.rootNode.addChildNode(node)
        guard abs(x) < 200, abs(z) < 200 else { return }
        let lamp = SCNLight()
        lamp.type = .omni
        lamp.intensity = 530
        lamp.castsShadow = false
        lamp.attenuationStartDistance = 2
        lamp.attenuationEndDistance = 18
        lamp.color = UIColor(red: 1, green: 0.80, blue: 0.61, alpha: 1)
        let source = SCNNode()
        source.light = lamp
        source.position = SCNVector3(Float(x),7.29,Float(z-2.52))
        streetLampLights.addChildNode(source)
    }

    private func buildCinematicDetails() {
        // Reusable PBR meshes, deliberately visual-only: no effect on driving.
        let metal = material(UIColor(red: 0.22, green: 0.26, blue: 0.29, alpha: 1), roughness: 0.36)
        metal.metalness.contents = 0.78
        let glass = material(UIColor(red: 0.12, green: 0.23, blue: 0.30, alpha: 1), roughness: 0.14)
        glass.metalness.contents = 0.16
        let pavement = material(UIColor(red: 0.29, green: 0.29, blue: 0.28, alpha: 1), roughness: 0.88)
        let painted = material(UIColor(red: 0.88, green: 0.84, blue: 0.67, alpha: 1), roughness: 0.7)
        func box(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat,
                 _ x: Float, _ y: Float, _ z: Float, _ surface: SCNMaterial) {
            let geometry = SCNBox(width: width, height: height, length: depth, chamferRadius: 0.045)
            geometry.firstMaterial = surface
            let node = SCNNode(geometry: geometry)
            node.position = SCNVector3(x, y, z)
            node.castsShadow = false
            cinematicDetails.addChildNode(node)
        }
        // Roadside objects stay beyond the 12m road half-width and cannot
        // obstruct the collision/traffic grid. Instances share material data.
        for road in stride(from: -450, through: 450, by: 150) {
            for segment in stride(from: -375, through: 375, by: 75) {
                let x = Float(road) + 15.8
                let z = Float(segment)
                box(2.5, 0.18, 1.5, x, 0.20, z, pavement)
                box(0.12, 2.3, 0.12, x, 1.4, z, metal)
                box(1.55, 0.85, 0.16, x, 2.85, z, glass)
                box(1.7, 0.09, 0.21, x, 3.31, z, metal)
                box(1.7, 0.09, 0.21, x, 2.39, z, metal)
                for offset in [-1.0, 1.0] {
                    box(0.16, 0.24, 0.16, x + Float(offset), 0.29, z, metal)
                }
                // A sheltered, illuminated transit kiosk in Ultra mode.
                let roof = SCNNode(geometry: SCNBox(width: 2.8, height: 0.13, length: 1.7, chamferRadius: 0.09))
                roof.geometry?.firstMaterial = metal
                roof.position = SCNVector3(x, 3.48, z)
                roof.castsShadow = false
                cinematicDetails.addChildNode(roof)
                cinematicFixtures.append(roof)
                // Painted lane-side reflector at each block approach.
                box(0.12, 0.012, 1.4, Float(road) + 10.6, 0.082,
                    z + 14, painted)
            }
        }
    }

    private func buildUnderpasses() {
        let concrete = material(UIColor(red: 0.30, green: 0.32, blue: 0.35, alpha: 1), roughness: 0.83)
        let ribs = material(UIColor(red: 0.17, green: 0.21, blue: 0.26, alpha: 1), roughness: 0.51)
        let lights = glowMaterial(UIColor(red: 1, green: 0.82, blue: 0.56, alpha: 1), intensity: 1.1)
        let tunnel = SCNNode()
        func beam(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, _ x: Float, _ y: Float, _ z: Float, _ mat: SCNMaterial) {
            let mesh = SCNBox(width: w, height: h, length: d, chamferRadius: 0.06)
            mesh.chamferSegmentCount = 1
            mesh.firstMaterial = mat
            let piece = SCNNode(geometry: mesh)
            piece.position = SCNVector3(x,y,z)
            tunnel.addChildNode(piece)
        }
        beam(25.2, 0.9, 78, 0, 7.2, 0, concrete)
        for side: Float in [-1,1] {
            beam(0.7, 7.0, 78, side*12.3, 3.5, 0, concrete)
            beam(0.5, 0.65, 78, side*11.9, 0.33, 0, ribs)
            for z in stride(from: -36, through: 36, by: 6) {
                beam(0.19, 6.2, 0.31, side*11.9, 3.7, Float(z), ribs)
                beam(0.18, 0.20, 2.0, side*11.75, 4.5, Float(z), lights)
            }
        }
        let prototype = tunnel.flattenedClone()
        let entrances = SCNNode()
        for lane in stride(from: -450, through: 450, by: 150) {
            let center = Float(CarDynamics.cityHalfLength + 2)
            for edge in [-center,center] {
                for horizontal in [false,true] {
                    let gate = prototype.clone()
                    gate.position = horizontal ? SCNVector3(edge,0,Float(lane)) : SCNVector3(Float(lane),0,edge)
                    gate.eulerAngles.y = horizontal ? .pi/2 : 0
                    entrances.addChildNode(gate)
                }
            }
        }
        scene.rootNode.addChildNode(entrances)
    }

    private func createCar() {
        car.name = "player-car"
        scene.rootNode.addChildNode(car)
        let boost = SCNLight()
        boost.type = .omni
        boost.intensity = 0
        boost.attenuationStartDistance = 0.5
        boost.attenuationEndDistance = 7
        boost.color = UIColor(red: 0.60, green: 0.14, blue: 1.0, alpha: 1)
        let boostNode = SCNNode()
        boostNode.position = SCNVector3(0, 0.42, 2.3)
        boostNode.light = boost
        car.addChildNode(boostNode)
        nitroLight = boost
        vehicleVisual.name = "car-visual-forward-minus-z"
        car.addChildNode(vehicleVisual)
        car.addChildNode(CityVisuals.vehicleShadow())
        installCarGeometry(style: .street)
    }

    private func createStuntRival() {
        stuntRival.name = "cinematic-stunt-rival"
        let paint = VehicleArt.mat(CarPaint.inferno.color, metal: 0.62, rough: 0.18)
        if let assembly = VehicleAssetLoader.installIfAvailable(style: .hyper,
                                                                  into: stuntRival,
                                                                  paint: paint,
                                                                  finish: .inferno) {
            stuntRivalFlames = assembly.flames
            stuntRivalFlames.forEach { $0.isHidden = false }
        } else {
            let body = SCNBox(width: 2.15, height: 0.70, length: 4.25, chamferRadius: 0.22)
            body.firstMaterial = paint
            stuntRival.addChildNode(SCNNode(geometry: body))
        }
        stuntRival.scale = SCNVector3(0.80, 0.80, 0.80)
        stuntRival.isHidden = true
        scene.rootNode.addChildNode(stuntRival)
    }

    private func installCarGeometry(style: CarStyle) {
        vehicleVisual.childNodes.forEach { $0.removeFromParentNode() }
        paintMaterial = VehicleArt.mat(displayedPaint.color, metal: 0.63, rough: 0.17)
        paintMaterial.clearCoat.contents = 0.72
        paintMaterial.clearCoatRoughness.contents = 0.12
        if let highDetail = VehicleAssetLoader.installIfAvailable(style: style,
                                                                  into: vehicleVisual,
                                                                  paint: paintMaterial, finish: displayedPaint) {
            bodyMaterials = highDetail.bodyMaterials
            wheelNodes = highDetail.wheels
            nitroFlames = highDetail.flames
            brakeLights = highDetail.brakeLights
            vehicleVisual.scale = SCNVector3(1, 1, 1)
        } else {
            let parts = VehicleArt.install(into: vehicleVisual, paint: paintMaterial)
            bodyMaterials = []
            wheelNodes = parts.wheels
            nitroFlames = parts.flames
            brakeLights = parts.brakeLights
            let tier = Float(style.rawValue)
            vehicleVisual.scale = SCNVector3(1 + tier * 0.07, 1 - tier * 0.025, 1 + tier * 0.08)
        }
        tireSpray.attach(to: vehicleVisual)
    }

    private func makeGhost() {
        let body = SCNBox(width: 2.28, height: 0.72, length: 4.6, chamferRadius: 0.23)
        body.firstMaterial = glowMaterial(UIColor(red: 1, green: 0.42, blue: 0.15, alpha: 0.76), intensity: 0.5)
        let node = SCNNode(geometry: body)
        node.position.y = 1.1
        rivalGhost.addChildNode(node)
        let cabin = SCNNode(geometry: SCNBox(width: 1.65, height: 0.65, length: 1.9, chamferRadius: 0.25))
        cabin.geometry?.firstMaterial = material(.black, roughness: 0.3)
        cabin.position.y = 1.6
        rivalGhost.addChildNode(cabin)
        rivalGhost.isHidden = true
        scene.rootNode.addChildNode(rivalGhost)
    }

    private func createCamera() {
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 62
        camera.camera?.wantsHDR = true
        camera.camera?.exposureOffset = -0.48
        camera.camera?.wantsExposureAdaptation = false
        camera.camera?.bloomIntensity = 0.18
        camera.camera?.bloomThreshold = 1.15
        camera.camera?.bloomBlurRadius = 8
        camera.camera?.vignettingIntensity = 0.20
        camera.camera?.screenSpaceAmbientOcclusionIntensity = 0.42
        camera.camera?.screenSpaceAmbientOcclusionRadius = 2.2
        camera.camera?.zNear = 0.08
        camera.camera?.zFar = 840
        camera.position = SCNVector3(3.5, 4, 47)
        let flare = CityVisuals.sunFlare()
        camera.addChildNode(flare)
        sunFlareNode = flare
        scene.rootNode.addChildNode(camera)
    }

    var pointOfView: SCNNode { camera }

    private func material(_ color: UIColor, roughness: CGFloat) -> SCNMaterial {
        let result = SCNMaterial()
        result.diffuse.contents = color
        result.roughness.contents = roughness
        result.lightingModel = .physicallyBased
        result.isDoubleSided = false
        return result
    }

    private func glowMaterial(_ color: UIColor, intensity: CGFloat) -> SCNMaterial {
        let result = material(color, roughness: 0.3)
        result.emission.contents = color
        result.emission.intensity = intensity
        return result
    }

    private func addBox(width: Double, height: Double, length: Double,
                        at position: SCNVector3, material: SCNMaterial, parent: SCNNode? = nil) {
        let geo = SCNBox(width: CGFloat(width), height: CGFloat(height),
                         length: CGFloat(length), chamferRadius: 0)
        geo.firstMaterial = material
        let node = SCNNode(geometry: geo)
        node.position = position
        (parent ?? scene.rootNode).addChildNode(node)
    }

    private func addCarBox(width: Double, height: Double, length: Double,
                           x: Double, y: Double, z: Double,
                           material: SCNMaterial, chamfer: CGFloat = 0) {
        let geo = SCNBox(width: CGFloat(width), height: CGFloat(height),
                         length: CGFloat(length), chamferRadius: chamfer)
        geo.firstMaterial = material
        let node = SCNNode(geometry: geo)
        node.position = SCNVector3(Float(x), Float(y), Float(z))
        car.addChildNode(node)
    }
}
