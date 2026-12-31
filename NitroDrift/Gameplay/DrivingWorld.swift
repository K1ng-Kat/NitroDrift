import Foundation
import UIKit
import SceneKit
import Metal
import simd

/// Procedural road-grid scene and an approachable arcade driving model.
/// All art is generated in code, so the first build needs no external assets.
final class DrivingWorld {
    let scene = SCNScene()
    let film = FilmShutter()
    private let cupGantry = CupGantry()
    private lazy var streets = StreetSystems(scene: scene)
    private lazy var tireTrails = TireTrails(scene: scene)
    private let tireSpray = TireSpray()
    private lazy var weatherFX = StreetWeather(scene: scene)
    private var displayedWeather: StreetWeatherMode = .dry
    private var mirror: PlanarRoadReflection?
    private var receivers: [SCNMaterial] = []
    private var vehicleGrid = VehicleLightGrid()
    private var lampState: Float = -1
    private var fallbackHeads: SCNMaterial?
    private let daylightPools = SCNNode()
    private var roadSurfaces: [SCNMaterial] = []

    private let car = SCNNode()
    private let vehicleVisual = SCNNode()
    private let camera = SCNNode()
    private var paintMaterial = SCNMaterial()
    private var nitroFlames: [SCNNode] = []
    private var brakeLights: [SCNMaterial] = []
    private var wheelNodes: [SCNNode] = []
    private let rivalGhost = SCNNode()
    private let personalGhost = GhostProjection()
    private let deliveryBeacon = DeliveryBeacon()

    private var dynamics = CarDynamics()
    private var positionX = 0.0
    private var positionZ = 35.0
    private var heading = 0.0
    private var velocity = 0.0
    private var currentNitro = 100.0
    private var elapsed = 0.0
    private var hudElapsed = 0.0
    private var driftElapsed = 0.0
    private var lastResetToken = -1
    private var lastPhase: GamePhase = .menu
    private var displayedPaint: CarPaint = .electricBlue
    private var displayedStyle: CarStyle = .street
    private let customs = VehicleCustoms()
    private var cameraLookTarget = SCNVector3(0, 1.1, 28)
    private var impactShake = 0.0
    private var currentQuality: GraphicsQuality?
    private var directionalLight: SCNLight?
    private var ambientLight: SCNLight?
    private var displayedTimeOfDay: StreetTimeOfDay?
    private var city: InstancedMesh?
    var hasFrameCounter: Bool { city != nil }
    var renderedFrames: Int { city?.renderedFrames ?? 0 }
    private let cinematicDetails = SCNNode()
    private var cinematicFixtures: [SCNNode] = []

    init(style: CarStyle, paint: CarPaint, time: StreetTimeOfDay,
         quality: GraphicsQuality, weather: StreetWeatherMode) {
        displayedStyle = style
        displayedPaint = paint
        createEnvironment()
        cinematicDetails.name = "cinematic-streetscape"
        scene.rootNode.addChildNode(cinematicDetails)
        buildCinematicDetails()
        createCar()
        createCamera()
        makeGhost()
        _ = streets
        _ = tireTrails
        configureGraphics(quality)
        configureTimeOfDay(time)
        configureWeather(weather, quality: quality)
        resetCar()
    }

    func advance(_ dt: TimeInterval, session: GameSession, stageOnly: Bool = false) {
        let delta = min(1.0 / 20.0, max(0.0, dt))
        elapsed += delta

        if currentQuality != session.graphicsQuality || displayedWeather != session.weather {
            if currentQuality != session.graphicsQuality { configureGraphics(session.graphicsQuality) }
            configureWeather(session.weather, quality: session.graphicsQuality)
        }
        if displayedTimeOfDay != session.timeOfDay {
            configureTimeOfDay(session.timeOfDay)
        }
        weatherFX.update(x: positionX, z: positionZ)

        let startX = positionX, startZ = positionZ
        let reset = lastResetToken != session.resetToken
        if reset {
            lastResetToken = session.resetToken
            resetCar()
            streets.reset(mode: session.mode, session: session)
        }

        if reset || lastPhase != session.phase {
            personalGhost.reset(session)
        }
        if lastPhase != session.phase {
            lastPhase = session.phase
            // start(), goToMenu() and pause already clear old inputs. Keep
            // a touch that began while the first frame was being prepared.
            if session.phase != .driving { session.input.clear() }
        }

        if displayedPaint != session.paint {
            displayedPaint = session.paint
            VehicleFinish.recolor(paintMaterial, session.paint.color)
        }

        if displayedStyle != session.carStyle {
            displayedStyle = session.carStyle
            installCarGeometry(style: session.carStyle)
        }
        customs.sync(displayedStyle, chassis: car, body: vehicleVisual, paint: paintMaterial,
                     fallback: fallbackHeads != nil)

        if session.phase == .driving && !session.isPaused && !stageOnly && !session.waitForLights(delta) {
            simulate(delta, session: session)
            personalGhost.advance(session, source: vehicleVisual, scene: scene,
                                  x: positionX, z: positionZ, heading: heading)
        } else {
            personalGhost.hide()
            nitroFlames.forEach { $0.isHidden = true }
            tireSpray.update(wet: false, speed: 0, quality: session.graphicsQuality)
        }

        let gp = session.phase == .driving ? session.cupRace : nil
        streets.showGrid(gp, x: positionX, z: positionZ, heading: heading, camera: session.cameraMode)
        cupGantry.update(in: scene, course: session.raceResult == nil ? gp?.course : nil,
                         passed: session.courseRace?.splits.count ?? 0,
                         x: positionX, z: positionZ, cameraMode: session.cameraMode)
        deliveryBeacon.update(session, scene: scene, x: positionX, z: positionZ)
        if session.mode == .online && session.phase == .driving && OnlineRacing.shared.connected,
           let rival = OnlineRacing.shared.remoteState {
            rivalGhost.isHidden = false
            rivalGhost.position = SCNVector3(Float(rival.x), 0.05, Float(rival.z))
            rivalGhost.eulerAngles.y = Float(-rival.heading)
        } else {
            rivalGhost.isHidden = true
        }
        let brake = isBraking(session.input, easyDrive: session.easyDrive)
        let power: Float = session.timeOfDay == .night ? (brake ? 2 : 1) : 0
        if lampState != power {
            paintMaterial.setValue(power, forKey: "ndNightBrake")
            lampState = power
        }
        if session.phase == .driving && !reset {
            // Follow the chassis translation exactly. Interpolate only changes
            // to the relative pose (turns and camera mode transitions).
            let dx = Float(positionX - startX)
            let dz = Float(positionZ - startZ)
            camera.simdPosition += SIMD3<Float>(dx, 0, dz)
            cameraLookTarget.x += dx
            cameraLookTarget.z += dz
        }
        updateCamera(delta, session: session, snap: reset)
        let shutter = film.update(eye: camera, dt: dt, session: session, speed: abs(velocity))
        city?.update(camera: camera.position, time: session.timeOfDay,
                     wet: session.weather == .rain, signals: streets.citySignals.lenses,
                     elapsed: elapsed, quality: session.graphicsQuality,
                     shutter: shutter, recording: film.recording)
    }

    func uploadVehicleLights(queue: MTLCommandQueue) {
        guard displayedTimeOfDay == .night, let lights = city?.lights else { return }
        vehicleGrid.reset()
        // Half-spacing, height and distance from chassis origin in metres.
        // The final component is the beam range or red spill intensity.
        var head: SIMD4<Float>, tail: SIMD4<Float>
        switch displayedStyle {
        case .street: head = [0.63, 0.63, 2.16, 32]; tail = [0.58, 0.69, 2.15, 5]
        case .sport:  head = [0.49, 0.54, 2.17, 32]; tail = [0.47, 0.68, 2.11, 5]
        case .hyper:  head = [0.62, 0.40, 2.27, 32]; tail = [0.46, 0.71, 2.18, 5]
        }
        if fallbackHeads != nil {
            head = [0.76, 1.06, 2.30, 32]
            tail = [0.80, 0.97, 2.25, 5]
            head.x *= vehicleVisual.scale.x
            head.z *= vehicleVisual.scale.z
            tail.x *= vehicleVisual.scale.x
            tail.z *= vehicleVisual.scale.z
        }
        if lampState > 1 { tail.w = 10 }
        let f = car.simdWorldFront
        vehicleGrid.add(position: [car.position.x, car.position.z], forward: [f.x, f.z], head: head, tail: tail)
        streets.collectLights(in: &vehicleGrid, near: [camera.position.x, camera.position.z])
        lights.upload(vehicleGrid, queue: queue)
    }

    func renderExposure(pixels: CGSize, queue: MTLCommandQueue) {
        city?.setExposure(film.render(scene: scene, pixels: pixels, queue: queue))
    }

    private func configureWeather(_ weather: StreetWeatherMode, quality: GraphicsQuality) {
        displayedWeather = weather
        let wet = weather == .rain
        weatherFX.configure(wet: wet && city?.lights == nil, quality: quality)
        if !wet, mirror != nil {
            mirror = nil
            for surface in roadSurfaces {
                CityVisuals.setReflection(nil, on: surface)
                city?.lights?.setNight(displayedTimeOfDay == .night, on: surface)
            }
        }
        scene.fogStartDistance = wet ? 100 : 150
        scene.fogEndDistance = wet ? 330 : 440
    }

    func prepareRoad(pixels: CGSize, queue: MTLCommandQueue) {
        guard displayedWeather == .rain else { return }
        if mirror == nil { mirror = PlanarRoadReflection(scene: scene, queue: queue) }
        mirror?.prepare(pixels: pixels, surfaces: roadSurfaces,
                        lights: displayedTimeOfDay == .night ? city?.lights : nil)
    }

    func reflectRoad(from eye: SCNNode, pixels: CGSize, queue: MTLCommandQueue) {
        guard displayedWeather == .rain else { return }
        if mirror == nil { mirror = PlanarRoadReflection(scene: scene, queue: queue) }
        mirror?.render(from: eye, pixels: pixels, surfaces: roadSurfaces,
                       lights: displayedTimeOfDay == .night ? city?.lights : nil)
    }

    private func configureTimeOfDay(_ mode: StreetTimeOfDay) {
        displayedTimeOfDay = mode
        let night = mode == .night
        daylightPools.isHidden = night
        for material in receivers + roadSurfaces {
            city?.lights?.setNight(night, on: material)
        }
        illuminatePlayer(night)
        streets.illuminate(using: city?.lights, night: night)
        configureBloom()
        let sky = CityVisuals.sky(mode)
        scene.background.contents = sky
        scene.lightingEnvironment.contents = mode == .night
            ? (CityVisuals.urbanLightingProbe() ?? sky) : sky
        switch mode {
        case .day:
            ambientLight?.intensity = 1050
            ambientLight?.color = UIColor(red: 0.77, green: 0.87, blue: 1, alpha: 1)
            directionalLight?.intensity = 2650
            directionalLight?.color = UIColor(red: 1, green: 0.94, blue: 0.82, alpha: 1)
            scene.lightingEnvironment.intensity = 1.9
            scene.fogColor = UIColor(red: 0.54, green: 0.68, blue: 0.78, alpha: 1)
            camera.camera?.exposureOffset = -0.12
        case .sunset:
            ambientLight?.intensity = 720
            ambientLight?.color = UIColor(red: 0.81, green: 0.70, blue: 0.78, alpha: 1)
            directionalLight?.intensity = 2380
            directionalLight?.color = UIColor(red: 1, green: 0.69, blue: 0.43, alpha: 1)
            scene.lightingEnvironment.intensity = 1.8
            scene.fogColor = UIColor(red: 0.38, green: 0.31, blue: 0.35, alpha: 1)
            camera.camera?.exposureOffset = 0.0
        case .night:
            ambientLight?.intensity = 300
            ambientLight?.color = UIColor(red: 0.53, green: 0.65, blue: 1, alpha: 1)
            directionalLight?.intensity = 690
            directionalLight?.color = UIColor(red: 0.70, green: 0.79, blue: 0.98, alpha: 1)
            scene.lightingEnvironment.intensity = 0.90
            scene.fogColor = UIColor(red: 0.02, green: 0.03, blue: 0.065, alpha: 1)
            camera.camera?.exposureOffset = -0.50
        }
    }

    private func configureBloom() {
        // The night compositor combines the existing bright pass with
        // the medium in HDR. Do not add a second camera bloom on top.
        let night = displayedTimeOfDay == .night
        let dayBloom: CGFloat = currentQuality == .ultra ? 0.34 : currentQuality == .cinematic ? 0.24 : 0
        camera.camera?.wantsHDR = night || currentQuality != .balanced
        camera.camera?.bloomThreshold = night ? 1.75 : 1.15
        camera.camera?.bloomIntensity = night ? 0 : dayBloom
    }

    private func configureGraphics(_ quality: GraphicsQuality) {
        currentQuality = quality
        let cinematic = quality != .balanced
        let ultra = quality == .ultra
        configureBloom()
        camera.camera?.vignettingIntensity = 0 // The final film pass owns the vignette.
        camera.camera?.screenSpaceAmbientOcclusionIntensity = ultra ? 0.47 : cinematic ? 0.32 : 0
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
        dynamics.reset()
        positionX = dynamics.x
        positionZ = dynamics.z
        heading = dynamics.heading
        velocity = 0
        currentNitro = 100
        hudElapsed = 0
        driftElapsed = 0
        impactShake = 0
        tireTrails.reset()
        car.position = SCNVector3(0, 0, 35)
        car.eulerAngles = SCNVector3Zero
        vehicleVisual.eulerAngles = SCNVector3Zero
    }

    private func isBraking(_ input: DriverInput, easyDrive: Bool) -> Bool {
        // In reverse it is the forward pedal that slows the car.
        if dynamics.gear < 0 {
            return input.gas || input.analogThrottle > 0.1 ||
                (easyDrive && !input.brake && input.analogBrake < 0.05)
        }
        return input.brake || input.analogBrake > 0.1
    }

    private func simulate(_ dt: Double, session: GameSession) {
        var input = session.input
        // Asphalt-inspired simplified layout: steering/brake/drift/nitro
        // with automatic forward throttle. Braking ALWAYS overrides auto gas.
        if session.easyDrive && !input.brake && input.analogBrake < 0.05 &&
           !input.handbrake && !input.gamepadHandbrake {
            input.gas = true
        }
        let canNitro = (input.nitro || input.gamepadNitro) && (input.gas || input.analogThrottle > 0.15) && currentNitro > 0.4 && velocity > 2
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
        var hitWall = false
        for _ in 0..<count {
            frame = dynamics.step(dt: substep, input: input, engine: session.engineLevel,
                                  handling: session.handlingLevel, brakes: session.brakeLevel,
                                  carTier: session.carStyle.rawValue,
                                  assist: session.handlingAssist, boosting: canNitro,
                                  surfaceGrip: session.weather == .rain ? 0.73 : 1.0,
                                  streetBounds: true)
            hitWall = hitWall || frame.hitWall
        }
        if hitWall { session.damage = min(100, session.damage + 0.08) }

        positionX = dynamics.x
        positionZ = dynamics.z
        heading = dynamics.heading
        // Keep the sign for wheel spin, collision speed, boost and race progress.
        velocity = dynamics.speed
        tireSpray.update(wet: session.weather == .rain, speed: abs(velocity),
                         quality: session.graphicsQuality)

        Career.shared.observe(dt: dt, velocity: velocity, boosting: canNitro,
                              rain: session.weather == .rain, night: session.timeOfDay == .night)
        let impact = streets.advance(dt, x: positionX, z: positionZ, speed: velocity, session: session)
        if impact > 0 {
            impactShake = min(1, impactShake + impact)
            dynamics.impact(strength: impact)
            velocity = dynamics.speed
        }

        car.position = SCNVector3(Float(positionX), Float(0.012 + sin(elapsed * 12) * min(abs(velocity), 24) * 0.00035), Float(positionZ))
        // Heading belongs to the world-facing root, not the rolling body.
        // Decoupling them prevents apparent sideways turns and tilt.
        car.eulerAngles = SCNVector3(0, Float(-heading), 0)
        vehicleVisual.eulerAngles = SCNVector3(Float(frame.pitch), 0, Float(frame.roll))

        for (index, wheel) in wheelNodes.enumerated() {
            // The wheels are physically oriented on the X axis.
            wheel.childNode(withName: "roll", recursively: false)?.eulerAngles.x += Float(velocity * dt / 0.49)
            if index < 2 { wheel.eulerAngles.y = Float(frame.steering * 0.90) }
        }

        let braking = isBraking(input, easyDrive: session.easyDrive)
        for lamp in brakeLights {
            lamp.emission.intensity = displayedTimeOfDay == .night ? (braking ? 11 : 6) : (braking ? 3.5 : 1.4)
        }

        for (index, flame) in nitroFlames.enumerated() {
            flame.isHidden = !canNitro
            if canNitro {
                flame.scale = SCNVector3(1, Float(0.85 + 0.17 * sin(elapsed * 27 + Double(index))), 1)
            }
        }

        let slip = abs(frame.slipAngle)
        tireTrails.update(dt: dt, x: positionX, z: positionZ, heading: heading,
                          speed: abs(velocity), slip: frame.slipAngle, yaw: dynamics.yawRate)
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
        if (hitWall || impact > 0), let run = session.delivery, run.clean, !run.pickup,
           run.job.service == .fragile {
            session.delivery?.clean = false
            session.notice("Cargo bumped  •  Base pay still available")
        }
        if session.mode == .freeRide {
            session.updateSkills(delta: dt, speed: velocity, sliding: slip > 0.075,
                                 boosting: canNitro, closePass: streets.cleanPass, collision: hitWall || impact > 0)
        }
        // Evaluate custom splits at the clock time of this position. Give
        // a gate reached exactly at the deadline precedence over timeout.
        if session.mode == .lab || session.mode == .cup {
            session.updateSprint(delta: dt, meters: velocity * dt)
            if session.raceResult == nil {
                session.observeStreets(x: positionX, z: positionZ, speed: velocity)
                session.checkCourseTimeout()
                session.updateGrid(x: positionX, z: positionZ)
            }
        } else {
            session.observeStreets(x: positionX, z: positionZ, speed: velocity)
            session.updateSprint(delta: dt, meters: velocity * dt)
        }

        hudElapsed += dt
        if hudElapsed >= 0.085 {
            // @Published invalidates the whole HUD even for equal values.
            // A newly spawned stationary car needs no repeated UI work.
            if session.playerX != positionX { session.playerX = positionX }
            if session.playerZ != positionZ { session.playerZ = positionZ }
            if session.playerHeading != heading { session.playerHeading = heading }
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
            let speed = Int((abs(velocity) * 3.6).rounded())
            let rpm = Int(frame.rpm)
            if session.speedKPH != speed { session.speedKPH = speed }
            if session.nitro != currentNitro { session.nitro = currentNitro }
            if session.gear != frame.gear { session.gear = frame.gear }
            if session.engineRPM != rpm { session.engineRPM = rpm }
            if session.lateralG != frame.lateralG { session.lateralG = frame.lateralG }
            if session.tireGrip != frame.gripUsage { session.tireGrip = frame.gripUsage }
            if session.destination != nil { session.refreshRoute() }
            hudElapsed = 0
        }
    }

    private func updateCamera(_ dt: Double, session: GameSession, snap: Bool) {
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
                let trailingDistance = 6.5
                desiredX = positionX - forwardX * trailingDistance
                desiredY = 2.45
                desiredZ = positionZ - forwardZ * trailingDistance
                targetX += forwardX * 10
                targetY = 1.25
                targetZ += forwardZ * 10
                let anticipate = max(-2.5, min(2.5, dynamics.yawRate * 2.2))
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

        // Keep the driving lens fixed through acceleration, nitro and braking.
        let desiredFOV = session.phase == .driving ? 61.0 : 57.0
        let oldFOV = Double(camera.camera?.fieldOfView ?? 68.0)
        if abs(oldFOV - desiredFOV) > 0.0001 {
            let next = snap ? desiredFOV : oldFOV + (desiredFOV - oldFOV) * min(1, dt * 3.4)
            camera.camera?.fieldOfView = CGFloat(abs(next - desiredFOV) < 0.001 ? desiredFOV : next)
        }

        impactShake *= exp(-dt * 10.0)
        if session.phase == .driving {
            desiredY += sin(elapsed * 47) * impactShake * 0.17
        }
        let targetLerp: Float = snap ? 1 : Float(1 - exp(-dt * 4.2))
        cameraLookTarget.x += (Float(targetX) - cameraLookTarget.x) * targetLerp
        cameraLookTarget.y += (Float(targetY) - cameraLookTarget.y) * targetLerp
        cameraLookTarget.z += (Float(targetZ) - cameraLookTarget.z) * targetLerp
        let lerp: Float = snap ? 1 : Float(min(1, dt * 5))
        camera.position = SCNVector3(
            camera.position.x + (Float(desiredX) - camera.position.x) * lerp,
            camera.position.y + (Float(desiredY) - camera.position.y) * lerp,
            camera.position.z + (Float(desiredZ) - camera.position.z) * lerp
        )
        // Construct a level orthonormal basis in every phase. No previous
        // camera roll survives a turn, a garage transition or a restart.
        let target = SIMD3(cameraLookTarget.x, cameraLookTarget.y, cameraLookTarget.z)
        var back = camera.simdPosition - target
        if back.x * back.x + back.z * back.z < 0.0001 {
            // Looking straight down has no unique horizon.
            back.x = -Float(sin(heading)) * 0.01
            back.z = Float(cos(heading)) * 0.01
        }
        back = simd_normalize(back)
        let right = simd_normalize(SIMD3<Float>(back.z, 0, -back.x))
        let up = simd_cross(back, right)
        camera.simdOrientation = simd_quatf(simd_float3x3(columns: (right, up, back)))
    }

    private func createEnvironment() {
        // Lighting and backdrop are configured from the selected time of day.
        // No persistent night-only darkness when selecting Daylight / Sunset.
        let skyTexture = CityVisuals.sky(.night)
        scene.background.contents = skyTexture
        scene.lightingEnvironment.contents = skyTexture
        scene.lightingEnvironment.intensity = 1.4
        scene.fogColor = UIColor(red: 0.02, green: 0.03, blue: 0.065, alpha: 1)
        scene.fogStartDistance = 150
        scene.fogEndDistance = 440

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 480
        ambientLight = ambient
        ambient.color = UIColor(red: 0.53, green: 0.65, blue: 1, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let moon = SCNLight()
        moon.type = .directional
        moon.intensity = 1070
        directionalLight = moon
        moon.color = UIColor(red: 0.70, green: 0.79, blue: 0.98, alpha: 1)
        let moonNode = SCNNode()
        moonNode.light = moon
        moonNode.eulerAngles = SCNVector3(-0.95, -0.5, -0.3)
        scene.rootNode.addChildNode(moonNode)

        let ground = SCNFloor()
        // The infinite ground must not occlude the below-road camera.
        ground.reflectivity = 0
        ground.firstMaterial = material(UIColor(red: 0.034, green: 0.043, blue: 0.071, alpha: 1), roughness: 0.85)
        let groundNode = SCNNode(geometry: ground)
        groundNode.categoryBitMask = PlanarRoadReflection.mainViewOnly
        groundNode.position.y = -0.08
        scene.rootNode.addChildNode(groundNode)

        let asphaltNS = CityVisuals.roadMaterial()
        let asphaltEW = CityVisuals.roadMaterial(horizontal: true)
        roadSurfaces = [asphaltNS, asphaltEW]
        let paving = StreetSurfaceBatch()
        let roadLines = CityVisuals.roadPaint(.lane)
        roadSurfaces.append(roadLines)

        for coordinate in stride(from: -450, through: 450, by: 150) {
            addBox(width: 24, height: 0.08, length: 1040,
                   at: SCNVector3(Float(coordinate), 0.025, 0), material: asphaltNS)
            addBox(width: 1040, height: 0.08, length: 24,
                   at: SCNVector3(0, 0.03, Float(coordinate)), material: asphaltEW)

            for marker in stride(from: -495, through: 495, by: 15) {
                // Avoid drawing lines directly through road intersections.
                if abs(Double(marker) - (Double(marker) / 150).rounded() * 150) < 17 { continue }
                paving.add(width: 0.20, height: 0.012, length: 6.0,
                       at: SCNVector3(Float(coordinate), 0.077, Float(marker)), material: roadLines)
                paving.add(width: 6.0, height: 0.012, length: 0.20,
                       at: SCNVector3(Float(marker), 0.078, Float(coordinate)), material: roadLines)
            }
        }

        // Raised sidewalks along blocks, leaving intersections open.
        let concrete = material(UIColor(red: 0.15, green: 0.16, blue: 0.19, alpha: 1), roughness: 0.89)
        let curb = material(UIColor(red: 0.32, green: 0.34, blue: 0.38, alpha: 1), roughness: 0.77)
        CityVisuals.finishPaving(concrete)
        CityVisuals.finishPaving(curb)
        receivers += [concrete, curb]
        for road in stride(from: -450, through: 450, by: 150) {
            for segment in stride(from: -375, through: 375, by: 150) {
                for side in [-1.0, 1.0] {
                    let edge = Double(road) + side * 13.25
                    paving.add(width: 2.0, height: 0.21, length: 125,
                           at: SCNVector3(Float(edge), 0.065, Float(segment)),
                           material: concrete)
                    paving.add(width: 0.19, height: 0.30, length: 125,
                           at: SCNVector3(Float(Double(road) + side * 12.05), 0.09, Float(segment)),
                           material: curb)
                    paving.add(width: 125, height: 0.21, length: 2.0,
                           at: SCNVector3(Float(segment), 0.066, Float(edge)),
                           material: concrete)
                    paving.add(width: 125, height: 0.30, length: 0.19,
                           at: SCNVector3(Float(segment), 0.09, Float(Double(road) + side * 12.05)),
                           material: curb)
                }
            }
        }

        let crossing = CityVisuals.roadPaint(.crosswalk)
        roadSurfaces.append(crossing)
        for x in [-150, 0, 150] {
            for z in [-150, 0, 150] {
                for stripe in -4...4 {
                    paving.add(width: 1.3, height: 0.008, length: 3.2,
                           at: SCNVector3(Float(x) + Float(stripe) * 2.0, 0.085, Float(z) + 17.5),
                           material: crossing)
                    paving.add(width: 3.2, height: 0.008, length: 1.3,
                           at: SCNVector3(Float(x) + 17.5, 0.087, Float(z) + Float(stripe) * 2.0),
                           material: crossing)
                }
            }
        }

        paving.install(in: scene)
        let authored = AuthoredCity.install(in: scene)
        city = InstancedMesh(scene: scene, buildings: !authored)

        // Keep the existing tree positions independent of the new building seed.
        var seed: UInt64 = authored ? 0x7d1c3062bd66c4b7 : 0xadcbbcdce1bb1617
        func random(_ maximum: Int) -> Int {
            seed = 2862933555777941757 &* seed &+ 3037000493
            return Int((seed >> 33) % UInt64(max(1, maximum)))
        }

        // Foreground foliage and planters add depth, scale and silhouettes.
        let trunks = material(UIColor(red: 0.23, green: 0.17, blue: 0.13, alpha: 1), roughness: 0.95)
        let leafMat = material(UIColor(red: 0.10, green: 0.17, blue: 0.12, alpha: 1), roughness: 0.93)
        receivers += [trunks, leafMat]
        // Build an irregular crown once, then share one mesh across all trees.
        let foliage = SCNNode()
        let clump = SCNSphere(radius: 1)
        clump.segmentCount = 9
        clump.firstMaterial = leafMat
        for i in 0..<31 {
            let a = Float(i) * 2.39996
            let t = Float(i) / 30
            let spread = sqrt(1 - t) * (0.58 + 0.19 * sin(a * 5.7))
            let tuft = SCNNode(geometry: clump)
            tuft.position = SCNVector3(cos(a) * spread, 1.52 * t - 0.75, sin(a) * spread)
            let radius = 0.44 + 0.13 * cos(a * 3.7)
            tuft.scale = SCNVector3(radius, radius * 1.24, radius)
            tuft.eulerAngles.y = a
            foliage.addChildNode(tuft)
        }
        let crown = foliage.flattenedClone()
        for road in [-300.0, -150, 0, 150, 300] {
            for segment in [-375.0, -225, -75, 75, 225, 375] {
                if random(3) == 0 { continue }
                // Keep the same random sequence but leave both pillars of each arch clear.
                let radius = Float(2.1 + Double(random(6)) * 0.15)
                if CitySite.allCases.contains(where: { $0.x == road && $0.z == segment }) { continue }
                let trunk = SCNNode(geometry: SCNCylinder(radius: 0.22, height: 5.1))
                trunk.geometry?.firstMaterial = trunks
                trunk.position = SCNVector3(Float(road + 15.6), 2.6, Float(segment))
                scene.rootNode.addChildNode(trunk)
                let canopy = crown.clone()
                canopy.scale = SCNVector3(radius, radius, radius)
                canopy.eulerAngles.y = Float(segment + road)
                canopy.position = SCNVector3(Float(road + 15.6), 6.5, Float(segment))
                canopy.castsShadow = true
                scene.rootNode.addChildNode(canopy)
            }
        }

        // Preserve the original day and sunset lighting. At night the
        // spatial grid replaces these approximate spawn-area lights.
        scene.rootNode.addChildNode(daylightPools)
        for x in [-150, 0, 150] {
            for z in [-150, 0, 150] {
                for side in [-1, 1] {
                    let pool = SCNNode()
                    pool.position = SCNVector3(Float(x + side * 10), 7.95, Float(z + side * 39))
                    let lamp = SCNLight()
                    lamp.type = .omni
                    lamp.intensity = 530
                    lamp.castsShadow = false
                    lamp.attenuationStartDistance = 2
                    lamp.attenuationEndDistance = 18
                    lamp.color = UIColor(red: 1, green: 0.80, blue: 0.61, alpha: 1)
                    pool.light = lamp
                    daylightPools.addChildNode(pool)
                }
            }
        }
    }

    private func buildCinematicDetails() {
        // Reusable PBR meshes, deliberately visual-only: no effect on driving.
        let metal = material(UIColor(red: 0.22, green: 0.26, blue: 0.29, alpha: 1), roughness: 0.36)
        metal.metalness.contents = 0.78
        let glass = material(UIColor(red: 0.12, green: 0.23, blue: 0.30, alpha: 1), roughness: 0.14)
        glass.metalness.contents = 0.16
        let pavement = material(UIColor(red: 0.29, green: 0.29, blue: 0.28, alpha: 1), roughness: 0.88)
        receivers += [metal, glass, pavement]
        let painted = CityVisuals.roadPaint(.reflector)
        roadSurfaces.append(painted)
        var shared: [SIMD3<Float>: SCNBox] = [:]
        func box(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat,
                 _ x: Float, _ y: Float, _ z: Float, _ surface: SCNMaterial) {
            let key = SIMD3(Float(width), Float(height), Float(depth))
            let geometry: SCNBox
            if let part = shared[key] { geometry = part }
            else {
                geometry = SCNBox(width: width, height: height, length: depth, chamferRadius: 0.045)
                geometry.firstMaterial = surface
                geometry.levelsOfDetail = [SCNLevelOfDetail(geometry: nil, worldSpaceDistance: 155)]
                shared[key] = geometry
            }
            let node = SCNNode(geometry: geometry)
            node.position = SCNVector3(x, y, z)
            node.castsShadow = false
            if surface === painted { node.categoryBitMask = PlanarRoadReflection.mainViewOnly }
            cinematicDetails.addChildNode(node)
        }
        // Roadside objects stay beyond the 12m road half-width and cannot
        // obstruct the collision/traffic grid. Instances share material data.
        let roofPart = SCNBox(width: 2.8, height: 0.13, length: 1.7, chamferRadius: 0.09)
        roofPart.firstMaterial = metal
        roofPart.levelsOfDetail = [SCNLevelOfDetail(geometry: nil, worldSpaceDistance: 155)]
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
                let roof = SCNNode(geometry: roofPart)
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

    private func createCar() {
        car.name = "player-car"
        scene.rootNode.addChildNode(car)
        vehicleVisual.name = "car-visual-forward-minus-z"
        car.addChildNode(vehicleVisual)
        // Soft chassis/tire contact shadow makes the car look grounded.
        let shadowMaterial = SCNMaterial()
        shadowMaterial.diffuse.contents = CityVisuals.contactShadow()
        shadowMaterial.lightingModel = .constant
        shadowMaterial.transparencyMode = .dualLayer
        shadowMaterial.writesToDepthBuffer = false
        shadowMaterial.isDoubleSided = true
        let shadow = SCNNode(geometry: SCNPlane(width: 3.3, height: 5.5))
        shadow.geometry?.firstMaterial = shadowMaterial
        shadow.position = SCNVector3(0, 0.076, 0)
        shadow.eulerAngles.x = -.pi / 2
        shadow.castsShadow = false
        shadow.categoryBitMask = 2
        car.addChildNode(shadow)
        installCarGeometry(style: displayedStyle)
    }

    private func installCarGeometry(style: CarStyle) {
        vehicleVisual.childNodes.forEach { $0.removeFromParentNode() }
        paintMaterial = VehicleFinish.paint(displayedPaint.color)
        if let highDetail = VehicleAssetLoader.installIfAvailable(style: style,
                                                                  into: vehicleVisual,
                                                                  paint: paintMaterial) {
            wheelNodes = highDetail.wheels
            nitroFlames = highDetail.flames
            brakeLights = highDetail.brakeLights
            vehicleVisual.scale = SCNVector3(1, 1, 1)
        } else {
            let parts = VehicleArt.install(into: vehicleVisual, paint: paintMaterial)
            wheelNodes = parts.wheels
            nitroFlames = parts.flames
            brakeLights = parts.brakeLights
            let tier = Float(style.rawValue)
            vehicleVisual.scale = SCNVector3(1 + tier * 0.07, 1 - tier * 0.025, 1 + tier * 0.08)
        }
        lampState = -1
        fallbackHeads = nil
        if !brakeLights.isEmpty {
            vehicleVisual.enumerateChildNodes { node, _ in
                if let lamp = node.geometry?.firstMaterial, lamp.name == "fallback-headlights" {
                    self.fallbackHeads = lamp
                }
            }
        }
        illuminatePlayer(displayedTimeOfDay == .night)
        // Tag only the visible vehicle for the sharp foreground pass.
        // The mirror includes this bit. Tire spray remains untagged.
        vehicleVisual.enumerateChildNodes { node, _ in
            if node.geometry != nil { node.categoryBitMask = FilmShutter.playerMask }
        }
        customs.bind(to: vehicleVisual)
        tireSpray.attach(to: vehicleVisual)
    }

    private func illuminatePlayer(_ night: Bool) {
        city?.lights?.setNight(night, on: paintMaterial)
        fallbackHeads?.emission.intensity = night ? 10 : 1.4
        for lamp in brakeLights { lamp.emission.intensity = night ? 6 : 1.4 }
        if fallbackHeads != nil {
            for node in vehicleVisual.childNodes where node.light != nil { node.isHidden = night }
        }
    }

    private func makeGhost() {
        let body = SCNBox(width: 2.28, height: 0.72, length: 4.6, chamferRadius: 0.23)
        body.firstMaterial = glowMaterial(UIColor(red: 1, green: 0.42, blue: 0.15, alpha: 0.76), intensity: 0.5)
        let node = SCNNode(geometry: body)
        node.position.y = 1.1
        rivalGhost.addChildNode(node)
        let cabin = SCNNode(geometry: SCNBox(width: 1.65, height: 0.65, length: 1.9, chamferRadius: 0.25))
        cabin.geometry?.firstMaterial = VehicleFinish.material(.glass)
        cabin.position.y = 1.6
        rivalGhost.addChildNode(cabin)
        rivalGhost.isHidden = true
        scene.rootNode.addChildNode(rivalGhost)
    }

    private func createCamera() {
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 70
        camera.camera?.wantsHDR = true
        camera.camera?.exposureOffset = -0.65
        camera.camera?.wantsExposureAdaptation = false
        camera.camera?.bloomIntensity = 0.24
        camera.camera?.bloomThreshold = 1.15
        camera.camera?.bloomBlurRadius = 8
        camera.camera?.vignettingIntensity = 0.26
        camera.camera?.screenSpaceAmbientOcclusionIntensity = 0.32
        camera.camera?.screenSpaceAmbientOcclusionRadius = 1.9
        camera.camera?.zNear = 0.08
        camera.camera?.zFar = 500
        camera.position = SCNVector3(3.5, 4, 47)
        scene.rootNode.addChildNode(camera)
    }

    var pointOfView: SCNNode { camera }

    private func material(_ color: UIColor, roughness: CGFloat) -> SCNMaterial {
        let result = SCNMaterial()
        result.diffuse.contents = color
        let rough = Float(roughness)
        SurfaceDetail.apply(to: result, scale: rough > 0.75 ? 38 : 95,
                            relief: 0.14 * rough * rough, roughness: rough)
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
                        at position: SCNVector3, material: SCNMaterial) {
        let geo = SCNBox(width: CGFloat(width), height: CGFloat(height),
                         length: CGFloat(length), chamferRadius: 0)
        geo.firstMaterial = material
        let node = SCNNode(geometry: geo)
        node.position = position
        if roadSurfaces.contains(where: { $0 === material }) {
            node.categoryBitMask = PlanarRoadReflection.mainViewOnly
        }
        scene.rootNode.addChildNode(node)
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
