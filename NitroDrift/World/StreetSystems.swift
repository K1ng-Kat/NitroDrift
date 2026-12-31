import Foundation
import simd
import SceneKit
import UIKit

/// Lightweight vehicle AI plus checkpoint-based events. All values are in metres.
/// No network or external art dependencies.
final class StreetSystems {
    struct MovingCar {
        let node: SCNNode
        var x: Double
        var z: Double
        var heading: Double
        var speed: Double
        var cruiseSpeed = 17.0
        let lane: Double
        let horizontal: Bool
        let isPolice: Bool
        var routeIndex: Int = 0
        var pass = ClosePass()
        var visible = true
    }

    static let checkpoints: [(Double, Double)] = [
        (0, -150), (150, -150), (300, -150),
        (300, 0), (150, 0), (0, 0),
        (0, 150), (150, 150), (300, 150)
    ]

    private let scene: SCNScene
    private var traffic: [MovingCar] = []
    private var rival: MovingCar?
    private var gridCars = [SCNNode]()
    private var gridActive = false
    private var police: [MovingCar] = []
    private var gates: [SCNNode] = []
    // One load of the lightest bundled car. Clones share the windows,
    // wheels, vertex buffers and atlas. Only body paint varies per car.
    private lazy var trafficPrototype: (node: SCNNode, paint: SCNMaterial)? = {
        let node = SCNNode()
        let paint = VehicleFinish.paint(.white)
        guard VehicleAssetLoader.installIfAvailable(style: .sport, into: node, paint: paint) != nil
            else { return nil }
        return (node, paint)
    }()
    private let farCutoff = SCNLevelOfDetail(geometry: nil, worldSpaceDistance: 165)
    private lazy var shadowGeometry: SCNPlane = {
        let plane = SCNPlane(width: 3.0, height: 5.45)
        let shade = SCNMaterial()
        shade.lightingModel = .constant
        shade.diffuse.contents = CityVisuals.contactShadow()
        shade.writesToDepthBuffer = false
        shade.isDoubleSided = true
        plane.firstMaterial = shade
        plane.levelsOfDetail = [farCutoff]
        return plane
    }()
    private var nightLights: NightLighting?
    private let headlights = NSHashTable<SCNMaterial>.weakObjects()
    private let taillights = NSHashTable<SCNMaterial>.weakObjects()
    private let paintwork = NSHashTable<SCNMaterial>.weakObjects()
    private var lastMode: DriveMode = .freeRide
    private var coolDown = 0.0
    private(set) var cleanPass = false
    private var tickTime = 0.0
    private var signalTime = 0.0
    let citySignals = CitySignals()

    init(scene: SCNScene) {
        self.scene = scene
        generateTraffic()
        makeGates()
    }

    func reset(mode: DriveMode, session: GameSession) {
        lastMode = mode
        coolDown = 0
        tickTime = 0
        cleanPass = false
        for i in traffic.indices {
            traffic[i].visible = mode != .cup
            traffic[i].node.isHidden = mode == .cup
            if mode != .cup {
                traffic[i].node.position = SCNVector3(Float(traffic[i].x), 0, Float(traffic[i].z))
            }
            traffic[i].pass = ClosePass()
        }
        if let rival { rival.node.removeFromParentNode() }
        rival = nil
        police.forEach { $0.node.removeFromParentNode() }
        police.removeAll()
        session.raceCheckpointTotal = (mode == .circuit || mode == .online) ? Self.checkpoints.count : 0
        session.raceCheckpoint = 0
        session.racePosition = mode == .cup ? 4 : 1

        if mode == .circuit {
            var bot = MovingCar(node: makeVehicle(color: UIColor(red: 1, green: 0.33, blue: 0.14, alpha: 1)),
                                x: 6, z: 35, heading: 0, speed: 20.5, lane: 0, horizontal: false, isPolice: false)
            bot.node.position = SCNVector3(6, 0, 35)
            bot.routeIndex = 0
            rival = bot
        } else if mode == .pursuit {
            for i in 0..<2 {
                let bot = MovingCar(node: makeVehicle(color: UIColor(red: 0.13, green: 0.19, blue: 0.29, alpha: 1),
                                                       police: true),
                                    x: Double(i * 7 - 4), z: Double(65 + i * 21),
                                    heading: 0, speed: 24, lane: 0, horizontal: false, isPolice: true)
                police.append(bot)
            }
            session.heat = 26
            session.wantedLevel = 2
        }
        gates.forEach { $0.isHidden = mode != .circuit && mode != .online }
        updateGateHighlight(index: 0)
    }

    /// Called by DrivingWorld after the player movement. Returns a bumper impact intensity.
    func advance(_ dt: Double, x: Double, z: Double, speed: Double, session: GameSession) -> Double {
        guard session.phase == .driving && !session.isPaused else { return 0 }
        tickTime += dt
        signalTime += dt
        citySignals.update(time: signalTime, delta: dt)
        if tickTime > 0.2 {
            tickTime = 0
            let district = CityDistrict.at(x: x, z: z).rawValue
            if session.district != district { session.district = district }
        }
        if session.mode == .cup { return 0 }
        coolDown = max(0, coolDown - dt)

        for i in traffic.indices {
            let car = traffic[i]
            let roadPosition = car.horizontal ? car.x : car.z
            let crossing = car.horizontal
                ? ceil(roadPosition / 150.0) * 150.0
                : floor(roadPosition / 150.0) * 150.0
            let distance = car.horizontal
                ? crossing - roadPosition : roadPosition - crossing
            let red = !CitySignals.isGreen(vertical: !car.horizontal, at: signalTime)
            // Slow toward the stop line; a vehicle already inside the
            // intersection may continue clearing it when the light changes.
            let needsStop = red && distance > 5 && distance < 29
            let desiredSpeed = needsStop ? max(0, (distance - 6) * 0.42) : car.cruiseSpeed
            let acceleration = desiredSpeed < car.speed ? -7.5 : 2.2
            traffic[i].speed += acceleration * dt
            if acceleration < 0 { traffic[i].speed = max(desiredSpeed, traffic[i].speed) }
            else { traffic[i].speed = min(desiredSpeed, traffic[i].speed) }
            traffic[i].x += (car.horizontal ? traffic[i].speed * dt : 0)
            traffic[i].z += (car.horizontal ? 0 : -traffic[i].speed * dt)
            if traffic[i].x > 365 { traffic[i].x = -365 }
            if traffic[i].z < -365 { traffic[i].z = 365 }
            // Continue to simulate every car for deterministic signals,
            // collisions and close passes. A hidden root skips the whole
            // imported subtree on every SceneKit and reflection pass.
            let dx = traffic[i].x - x, dz = traffic[i].z - z
            let radius = car.visible ? 202.0 : 190.0
            let visible = dx * dx + dz * dz < radius * radius
            if visible != car.visible {
                traffic[i].visible = visible
                car.node.isHidden = !visible
            }
            if visible && (!car.visible || car.x != traffic[i].x || car.z != traffic[i].z) {
                car.node.position = SCNVector3(Float(traffic[i].x), 0, Float(traffic[i].z))
            }
        }

        if session.mode == .circuit || session.mode == .online {
            updateCircuit(dt: dt, x: x, z: z, session: session)
        } else if session.mode == .pursuit {
            updatePolice(dt: dt, x: x, z: z, session: session)
        }

        // Check the arrays in place instead of concatenating all vehicles
        // into a new collection every frame. Preserve impact priority.
        cleanPass = false
        let scoring = session.scoringSkills
        var hit: MovingCar?
        for i in traffic.indices {
            let dx = traffic[i].x - x, dz = traffic[i].z - z
            let d = dx * dx + dz * dz
            if traffic[i].pass.check(distanceSquared: d, speed: speed, enabled: scoring && coolDown <= 0) {
                cleanPass = true
            }
            if hit == nil && d < 3.1 * 3.1 { hit = traffic[i] }
        }
        guard coolDown <= 0 else { return 0 }
        if hit == nil, let rival, hypot(rival.x - x, rival.z - z) < 3.1 { hit = rival }
        if hit == nil { hit = police.first { hypot($0.x - x, $0.z - z) < 3.1 } }
        guard let bot = hit else { return 0 }
        coolDown = 1.0
        session.damage = min(100, session.damage + min(25, abs(speed - bot.speed) * 0.3 + 8))
        session.feedback(.heavy)
        if session.soundEnabled { AudioDirector.shared.play(.crash) }
        if session.mode == .pursuit && bot.isPolice {
            session.heat = min(100, session.heat + 23)
        }
        return 0.39
    }

    private func updateCircuit(dt: Double, x: Double, z: Double, session: GameSession) {
        let checkpoints = Self.checkpoints
        let index = session.raceCheckpoint
        if index < checkpoints.count {
            let point = checkpoints[index]
            // Requires physically passing gates in order, not raw distance driven.
            if hypot(x - point.0, z - point.1) < 20 {
                session.raceCheckpoint += 1
                session.earn(75, reputation: 5)
                session.feedback(.light)
                if session.soundEnabled { AudioDirector.shared.play(.checkpoint) }
                updateGateHighlight(index: session.raceCheckpoint)
            }
        }

        if var bot = rival {
            let targetIndex = min(bot.routeIndex, checkpoints.count - 1)
            let target = checkpoints[targetIndex]
            let dx = target.0 - bot.x
            let dz = target.1 - bot.z
            let distance = hypot(dx, dz)
            if distance < 8 {
                bot.routeIndex += 1
            } else {
                let move = min(distance, bot.speed * dt)
                bot.x += dx / distance * move
                bot.z += dz / distance * move
                bot.heading = atan2(dx, -dz)
            }
            bot.node.position = SCNVector3(Float(bot.x), 0, Float(bot.z))
            bot.node.eulerAngles.y = Float(-bot.heading)
            rival = bot
            session.racePosition = bot.routeIndex > session.raceCheckpoint ? 2 : 1

            if bot.routeIndex >= checkpoints.count && session.raceCheckpoint < checkpoints.count {
                session.completeEvent(won: false, distance: session.raceCheckpoint,
                                      title: "RIVAL WINS", reward: 160)
            }
        }

        if session.mode == .online && OnlineRacing.shared.rivalCheckpoint >= checkpoints.count && session.raceCheckpoint < checkpoints.count {
            session.completeEvent(won: false, distance: session.raceCheckpoint, title: "RIVAL WINS", reward: 160)
        }

        if session.raceCheckpoint >= checkpoints.count && session.raceResult == nil {
            session.completeEvent(won: true, distance: checkpoints.count,
                                  title: "CIRCUIT VICTORY", reward: 1800)
        }
    }

    private func updatePolice(dt: Double, x: Double, z: Double, session: GameSession) {
        var closest = Double.greatestFiniteMagnitude
        for index in police.indices {
            let dx = x - police[index].x
            let dz = z - police[index].z
            let dist = hypot(dx, dz)
            closest = min(closest, dist)
            if dist > 0.2 {
                // Police choose the nearest cardinal grid corridor as the player moves.
                let desiredHeading = atan2(dx, -dz)
                var turn = desiredHeading - police[index].heading
                while turn > .pi { turn -= 2 * .pi }
                while turn < -.pi { turn += 2 * .pi }
                police[index].heading += max(-dt * 1.9, min(dt * 1.9, turn))
                police[index].x += sin(police[index].heading) * police[index].speed * dt
                police[index].z -= cos(police[index].heading) * police[index].speed * dt
                police[index].node.position = SCNVector3(Float(police[index].x), 0, Float(police[index].z))
                police[index].node.eulerAngles.y = Float(-police[index].heading)
            }
        }
        session.policeNearby = closest < 32
        if closest < 12 {
            session.heat = min(100, session.heat + dt * 5)
        } else if closest > 35 {
            session.heat = max(0, session.heat - dt * 2.4)
        }
        session.wantedLevel = min(5, max(0, Int(ceil(session.heat / 20))))
        if session.heat >= 100 && session.raceResult == nil {
            session.completeEvent(won: false, distance: 0, title: "BUSTED", reward: 0)
        }
    }

    private func generateTraffic() {
        let finishes = [
            UIColor(red: 0.28, green: 0.39, blue: 0.49, alpha: 1),
            UIColor(red: 0.89, green: 0.86, blue: 0.79, alpha: 1),
            UIColor(red: 0.50, green: 0.07, blue: 0.09, alpha: 1),
            UIColor(red: 0.17, green: 0.32, blue: 0.30, alpha: 1),
            UIColor(red: 0.47, green: 0.50, blue: 0.54, alpha: 1),
            UIColor(red: 0.73, green: 0.34, blue: 0.10, alpha: 1)
        ]
        for index in 0..<14 {
            let horizontal = index.isMultiple(of: 2)
            let coordinate = Double((index % 5 - 2) * 150) + (index.isMultiple(of: 3) ? 4.5 : -4.5)
            let crossing = Double((index * 53 % 620) - 310)
            let node = makeVehicle(color: finishes[index % finishes.count])
            let bot = MovingCar(node: node,
                                x: horizontal ? crossing : coordinate,
                                z: horizontal ? coordinate : crossing,
                                heading: horizontal ? .pi / 2 : 0,
                                speed: Double(11 + index % 8),
                                lane: coordinate,
                                horizontal: horizontal,
                                isPolice: false)
            node.position = SCNVector3(Float(bot.x), 0, Float(bot.z))
            node.eulerAngles.y = Float(-bot.heading)
            var driving = bot
            driving.cruiseSpeed = bot.speed
            traffic.append(driving)
        }
    }

    private func makeGates() {
        for point in Self.checkpoints {
            let root = SCNNode()
            root.position = SCNVector3(Float(point.0), 0, Float(point.1))
            for x in [-6.0, 6.0] {
                let post = SCNNode(geometry: SCNBox(width: 0.5, height: 7,
                                                     length: 0.5, chamferRadius: 0.1))
                post.position = SCNVector3(Float(x), 3.5, 0)
                post.geometry?.firstMaterial = glowing(.cyan)
                root.addChildNode(post)
            }
            let banner = SCNNode(geometry: SCNBox(width: 12.6, height: 0.45,
                                                   length: 0.5, chamferRadius: 0))
            banner.position.y = 7
            banner.geometry?.firstMaterial = glowing(.cyan)
            root.addChildNode(banner)
            root.isHidden = true
            scene.rootNode.addChildNode(root)
            gates.append(root)
        }
    }

    private func updateGateHighlight(index: Int) {
        for (i, gate) in gates.enumerated() {
            gate.isHidden = (lastMode != .circuit && lastMode != .online) || i != index
        }
    }

    private func glowing(_ color: UIColor) -> SCNMaterial {
        let mat = VehicleFinish.material(.lens, tint: color)
        mat.emission.contents = color
        mat.emission.intensity = 1.75
        return mat
    }

    // Reuse the exact rendered transforms, including police and rivals.
    // Non-contact races close the course to traffic. Suppress overlapping
    // cars in the player's lane and the chase-camera corridor on overtakes.
    func showGrid(_ race: GPRace?, x: Double, z: Double, heading: Double, camera: Int) {
        guard let race else {
            if gridActive {
                gridActive = false
                for car in gridCars { car.isHidden = true }
                for i in traffic.indices {
                    traffic[i].visible = true
                    traffic[i].node.isHidden = false
                }
            }
            return
        }
        gridActive = true
        if gridCars.isEmpty {
            for i in 0..<3 {
                let paint: CarPaint = [CarPaint.magenta, .sunburst, .venom][i]
                gridCars.append(makeVehicle(color: paint.color, gridIndex: i))
            }
        }
        let s = sin(heading), c = cos(heading)
        for i in race.drivers.indices {
            let car = gridCars[i], rival = race.drivers[i]
            let dx = rival.x - x, dz = rival.z - z
            let forward = dx * s - dz * c, lateral = abs(dx * c + dz * s)
            let back = camera == 0 ? -9.5 : -4.5
            let overlap = forward > back && forward < 4.65 && lateral < 2.25
            car.isHidden = rival.finished || overlap || dx * dx + dz * dz > 175 * 175
            if !car.isHidden {
                car.position = SCNVector3(Float(rival.x), 0, Float(rival.z))
                car.eulerAngles.y = -Float(rival.heading)
            }
        }
    }

    func collectLights(in grid: inout VehicleLightGrid, near eye: SIMD2<Float>) {
        func add(_ node: SCNNode) {
            guard !node.isHidden else { return }
            let position = SIMD2(node.position.x, node.position.z)
            guard simd_distance_squared(position, eye) < 150 * 150 else { return }
            let direction = node.simdWorldFront
            // Lens centres measured in the normalized model's local coordinates.
            if trafficPrototype != nil {
                grid.add(position: position, forward: [direction.x, direction.z],
                         head: [0.49, 0.54, 2.17, 23], tail: [0.47, 0.68, 2.11, 3.6])
            } else {
                grid.add(position: position, forward: [direction.x, direction.z],
                         head: [0.76, 1.06, 2.30, 23], tail: [0.80, 0.97, 2.25, 3.6])
            }
        }
        if gridActive {
            for car in gridCars { add(car) }
            return
        }
        for car in traffic where car.visible { add(car.node) }
        if let rival { add(rival.node) }
        for car in police { add(car.node) }
    }

    func illuminate(using lights: NightLighting?, night: Bool) {
        nightLights = night ? lights : nil
        for lamp in headlights.allObjects { lamp.emission.intensity = night ? 9 : 1.75 }
        for lamp in taillights.allObjects { lamp.emission.intensity = night ? 6 : 1.75 }
        for paint in paintwork.allObjects {
            paint.setValue(Float(night ? 1 : 0), forKey: "ndNightBrake")
            lights?.setNight(night, on: paint)
        }
    }

    private func makeVehicle(color: UIColor, police: Bool = false, gridIndex: Int? = nil) -> SCNNode {
        let root = SCNNode()
        let paint = VehicleFinish.paint(color)
        paintwork.add(paint)
        if let model = trafficPrototype {
            let body = model.node.clone()
            body.enumerateChildNodes { node, _ in
                guard let geometry = node.geometry else { return }
                if geometry.firstMaterial === model.paint, let panels = geometry.copy() as? SCNGeometry {
                    VehicleFinish.prepareBody(paint, original: model.paint,
                        transform: node.convertTransform(SCNMatrix4Identity, to: body), style: .sport)
                    panels.materials = [paint]
                    node.geometry = panels
                }
                node.geometry?.levelsOfDetail = [self.farCutoff]
            }
            root.addChildNode(body)
        } else {
            // Reuse the complete procedural coupe if an asset was omitted.
            let parts = VehicleArt.install(into: root, paint: paint)
            for child in root.childNodes {
                if child.light != nil { child.removeFromParentNode() }
                if let lamp = child.geometry?.firstMaterial, lamp.name == "fallback-headlights" {
                    headlights.add(lamp)
                    lamp.emission.intensity = nightLights != nil ? 9 : 1.75
                }
            }
            for lamp in parts.brakeLights {
                taillights.add(lamp)
                lamp.emission.intensity = nightLights != nil ? 6 : 1.75
            }
        }
        if let i = gridIndex {
            var look = GarageLook()
            look.wrap = GarageLook.Wrap.prize(GPCup.allCases[i])
            look.accent = [GarageLook.Accent.pearl, .carbon, .carbon][i]
            VehicleFinish.applyWrap(paint, look: look)
        }
        paint.setValue(Float(nightLights != nil ? 1 : 0), forKey: "ndNightBrake")
        nightLights?.setNight(true, on: paint)

        let contact = SCNNode(geometry: shadowGeometry)
        contact.position.y = 0.079
        contact.eulerAngles.x = -.pi / 2
        contact.castsShadow = false
        contact.categoryBitMask = PlanarRoadReflection.mainViewOnly
        root.addChildNode(contact)
        if police {
            let (_, upper) = root.boundingBox
            let roof = upper.y
            for x: Float in [-0.29, 0.29] {
                let beacon = SCNNode(geometry: SCNBox(width: 0.50, height: 0.18,
                                                        length: 0.35, chamferRadius: 0.06))
                beacon.geometry?.firstMaterial = glowing(x < 0 ? .red : .blue)
                beacon.position = SCNVector3(x, roof + 0.075, 0)
                root.addChildNode(beacon)
            }
        }
        scene.rootNode.addChildNode(root)
        return root
    }

}
