// Compiled into the CI simulator build only. Each capture uses the actual
// city, material shaders, light grids and render passes, with no HUD overlay.
import UIKit
import SceneKit

enum NightLightingShots {
    static func run(_ world: DrivingWorld, view: SCNView) {
        let test = GameSession()
        test.easyDrive = false
        test.weather = .dry
        test.graphicsQuality = .balanced
        test.start(.freeRide)
        for _ in 0..<36 { world.advance(0.05, session: test) }
        let car = world.scene.rootNode.childNode(withName: "player-car", recursively: false)!
        func verifyChase() {
            let eye = world.pointOfView
            precondition(abs((eye.camera?.fieldOfView ?? 0) - 61) < 0.05)
            precondition(abs(eye.position.y - 2.45) < 0.01)
            precondition(abs(eye.position.x - car.position.x) < 0.01)
            precondition(abs(eye.position.z - car.position.z - 6.5) < 0.01)
        }
        let main = SCNRenderer(device: view.device, options: nil)
        main.scene = world.scene
        main.autoenablesDefaultLighting = false
        let probe = SCNNode()
        probe.camera = SCNCamera()
        probe.camera?.fieldOfView = 56
        probe.camera?.zNear = 0.08
        probe.camera?.zFar = 500
        let grid = ScreenSpaceWater.referenceGrid()
        let size = CGSize(width: 1280, height: 640)
        func take(_ name: String, _ eye: SCNVector3? = nil, _ target: SCNVector3 = SCNVector3Zero,
                  glow: Bool = true, dt: Double? = 0.016, capture: Bool = false) {
            if let dt { world.advance(dt, session: test) }
            if eye == nil {
                precondition(abs(world.pointOfView.simdWorldRight.y) < 0.001, "Camera roll in " + name)
            }
            // Compare matched frames with no in-scattering or no rain geometry.
            if name == "still" {
                world.scene.rootNode.childNode(withName: "illuminated-rain", recursively: false)?.isHidden = true
            }
            if let eye {
                probe.position = eye
                probe.look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
                main.pointOfView = probe
            } else { main.pointOfView = world.pointOfView }
            let night = test.timeOfDay == .night
            let refract = test.weather == .rain && test.graphicsQuality == .ultra && test.screenRefractionEnabled
            if refract { world.scene.rootNode.addChildNode(grid) }
            main.technique = ScreenSpaceWater.makeTechnique(night: night, refraction: refract, bloom: glow, recording: capture, air: name != "clear")
            probe.camera?.wantsHDR = world.pointOfView.camera?.wantsHDR ?? false
            probe.camera?.wantsExposureAdaptation = false
            probe.camera?.exposureOffset = world.pointOfView.camera?.exposureOffset ?? 0
            probe.camera?.bloomThreshold = world.pointOfView.camera?.bloomThreshold ?? 1.75
            probe.camera?.bloomIntensity = world.pointOfView.camera?.bloomIntensity ?? 0
            probe.camera?.bloomBlurRadius = 8
            let saved = main.pointOfView?.camera?.bloomIntensity ?? 0
            if !glow { main.pointOfView?.camera?.bloomIntensity = 0 }
            SCNTransaction.flush()
            if let queue = main.commandQueue {
                if night { world.uploadVehicleLights(queue: queue) }
                if test.weather == .rain {
                    world.reflectRoad(from: main.pointOfView!, pixels: size, queue: queue)
                }
                if capture { world.renderExposure(pixels: size, queue: queue) }
            }
            SCNTransaction.flush()
            let image = main.snapshot(atTime: 2.0, with: size, antialiasingMode: .multisampling2X)
            let path = URL.documentsDirectory.appending(path: "pbr-" + name + ".png")
            try? image.pngData()?.write(to: path, options: .atomic)
            if !glow { main.pointOfView?.camera?.bloomIntensity = saved }
            if refract { grid.removeFromParentNode() }
        }
        take("dry")
        take("clear", dt: 0)
        take("noGlow", glow: false, dt: 0)
        take("lamps", SCNVector3(-3, 9, 53), SCNVector3(8, 0.2, 34))
        take("front", SCNVector3(3.5, 1.25, 25), SCNVector3(0, 1, 35))
        take("shop", SCNVector3(6, 2, 42), SCNVector3(18, 4, 32))
        test.graphicsQuality = .ultra
        test.weather = .rain
        take("chase")
        verifyChase()
        take("wetLamps", SCNVector3(-3, 9, 53), SCNVector3(8, 0.2, 34))
        take("beams", SCNVector3(7, 1.4, 23), SCNVector3(0, 1.35, 33))
        take("cones", SCNVector3(3, 2.1, 51), SCNVector3(10, 3.9, 37))
        take("still", SCNVector3(3, 2.1, 51), SCNVector3(10, 3.9, 37), dt: 0)
        take("fall", SCNVector3(3, 2.1, 51), SCNVector3(10, 3.9, 37), dt: 0.025)
        take("shaft", SCNVector3(3, 2.2, 26), SCNVector3(10, 4.0, 39))
        take("head", SCNVector3(6.5, 1.35, 30.2), SCNVector3(0, 0.94, 33.8))
        take("haze", SCNVector3(3, 1.45, 55), SCNVector3(9, 2.4, 34))
        test.input.brake = true
        take("brake", SCNVector3(-2, 1.45, 41), SCNVector3(0, 0.64, 35))
        test.input.brake = false
        test.graphicsQuality = .cinematic
        take("street", SCNVector3(1.5, 1.3, 34), SCNVector3(9.4, 0.65, 24))
        take("night", SCNVector3(18, 1.4, -2), SCNVector3(31, 0.7, -8))
        test.carStyle = .sport
        take("apex")
        test.carStyle = .hyper
        take("vortex")
        test.carStyle = .street
        test.timeOfDay = .day
        take("day", SCNVector3(1.5, 1.3, 34), SCNVector3(9.4, 0.65, 24))
        test.timeOfDay = .night
        test.graphicsQuality = .ultra
        test.start(.freeRide)
        world.advance(1.0 / 60.0, session: test)
        test.input.gas = true
        for _ in 0..<128 { world.advance(0.05, session: test) }
        // The exact same pose, mask, rain and grain for all three exposures.
        world.film.recording = true
        take("motion", dt: 1.0 / 60.0)
        precondition(test.speedKPH > 20)
        verifyChase()
        take("capture", dt: nil, capture: true)
        world.film.recording = false
        take("frozen", dt: 0)
        test.input.analogSteering = 0.35
        for _ in 0..<12 { world.advance(1.0 / 60.0, session: test) }
        world.film.recording = true
        take("turn")
        take("turnCapture", dt: nil, capture: true)
        world.film.recording = false
        test.cameraMode = 1
        for _ in 0..<28 { world.advance(1.0 / 60.0, session: test) }
        take("hood")
        test.cameraMode = 2
        for _ in 0..<38 { world.advance(1.0 / 60.0, session: test) }
        take("aerial")
        test.input.clear()
        test.cameraMode = 0
        // Drive nose-first into the first curb, then release steering and
        // accelerate away. Use the regular input path for both captures.
        test.start(.freeRide)
        world.advance(0.05, session: test)
        test.input.gas = true
        for _ in 0..<10 { world.advance(0.05, session: test) }
        test.input.analogSteering = 1
        for _ in 0..<75 {
            world.advance(0.05, session: test)
            if car.position.x >= 10.899 { break }
        }
        precondition(abs(car.position.x - 10.9) < 0.002)
        let contactZ = car.position.z
        take("contact", dt: nil)
        test.input.analogSteering = 0
        for _ in 0..<44 { world.advance(0.05, session: test) }
        precondition(car.position.x < 10.5 && abs(car.position.z - contactZ) > 4)
        take("escape", dt: nil)
        test.input.clear()
        test.weather = .dry
        test.start(.freeRide)
        for _ in 0..<36 { world.advance(0.05, session: test) }
        take("back")
    }
}
