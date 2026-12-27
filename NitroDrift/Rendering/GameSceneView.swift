import SwiftUI
import UIKit
import SceneKit

/// Hosts the native 3D scene. CADisplayLink runs simulation on the main thread,
/// which also owns the SwiftUI HUD and mutable GameSession state.
struct GameSceneView: UIViewRepresentable {
    @ObservedObject var session: GameSession

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.scene = context.coordinator.world.scene
        view.pointOfView = context.coordinator.world.pointOfView
        view.backgroundColor = UIColor(red: 0.01, green: 0.02, blue: 0.04, alpha: 1)
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.antialiasingMode = session.graphicsQuality == .balanced ? .multisampling2X : .multisampling4X
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = true
        view.isJitteringEnabled = session.graphicsQuality == .ultra
        view.isPlaying = true
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-ndMaterialViews") {
            let world = context.coordinator.world
            let test = GameSession()
            test.graphicsQuality = .balanced
            test.weather = .dry
            test.start(.freeRide)
            for _ in 0..<36 { world.advance(0.05, session: test) }
            let probe = SCNNode()
            probe.camera = SCNCamera()
            probe.camera?.fieldOfView = 56
            probe.camera?.zNear = 0.08
            probe.camera?.zFar = 500
            let renderer = SCNRenderer(device: view.device, options: nil)
            renderer.scene = world.scene
            renderer.autoenablesDefaultLighting = false
            func capture(_ name: String, _ time: StreetTimeOfDay, _ eye: SCNVector3? = nil,
                         _ target: SCNVector3 = SCNVector3Zero) {
                test.timeOfDay = time
                world.advance(0.016, session: test)
                if let eye {
                    probe.position = eye
                    probe.look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
                    renderer.pointOfView = probe
                } else {
                    renderer.pointOfView = world.pointOfView
                }
                SCNTransaction.flush()
                let image = renderer.snapshot(atTime: 2, with: CGSize(width: 1280, height: 640), antialiasingMode: .multisampling2X)
                let path = URL.documentsDirectory.appending(path: "pbr-" + name + ".png")
                try? image.pngData()?.write(to: path, options: .atomic)
            }
            capture("chase", .sunset)
            capture("car", .day, SCNVector3(3.65, 1.24, 37.15), SCNVector3(0, 0.65, 35))
            capture("road", .day, SCNVector3(2.5, 2.45, 33.9), SCNVector3(2.5, 0, 29.8))
            capture("windows", .night, SCNVector3(9, 6, 38), SCNVector3(19, 7.5, 30))
            capture("wall", .day, SCNVector3(6, 4, 45), SCNVector3(19, 6.5, 31))
            test.carStyle = .sport
            capture("apex", .day, SCNVector3(-3.6, 1.35, 38), SCNVector3(0, 0.6, 35))
            test.carStyle = .hyper
            capture("vortex", .sunset, SCNVector3(3.6, 1.35, 38), SCNVector3(0, 0.6, 35))
            test.carStyle = .street
            test.weather = .rain
            capture("wet", .sunset)
        }
        #endif
        context.coordinator.start()
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        // HUD state updates frequently: don't reset the renderer AA mode
        // unless the player actually changed the graphics preset.
        let desired: SCNAntialiasingMode = session.graphicsQuality == .balanced
            ? .multisampling2X : .multisampling4X
        if uiView.antialiasingMode != desired {
            uiView.antialiasingMode = desired
        }
        uiView.isJitteringEnabled = session.graphicsQuality == .ultra
        let useRefraction = session.graphicsQuality == .ultra
            && session.weather == .rain
            && session.screenRefractionEnabled
        if context.coordinator.refractionActive != useRefraction {
            if useRefraction {
                if context.coordinator.refractionTechnique == nil {
                    context.coordinator.refractionTechnique = ScreenSpaceWater.makeTechnique()
                }
                uiView.technique = context.coordinator.refractionTechnique
                context.coordinator.refractionActive = uiView.technique != nil
            } else {
                uiView.technique = nil
                context.coordinator.refractionActive = false
            }
        }
    }

    static func dismantleUIView(_ uiView: SCNView, coordinator: Coordinator) {
        coordinator.stop()
        uiView.technique = nil
        uiView.isPlaying = false
    }

    final class Coordinator: NSObject {
        let session: GameSession
        let world = DrivingWorld()
        private let gamepad = RacingGamepad()
        var refractionTechnique: SCNTechnique?
        var refractionActive = false
        private var displayLink: CADisplayLink?
        private var previousTimestamp: CFTimeInterval = 0

        init(session: GameSession) {
            self.session = session
        }

        func start() {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        func stop() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func tick(_ display: CADisplayLink) {
            let dt = previousTimestamp > 0 ? display.timestamp - previousTimestamp : 1.0 / 60.0
            previousTimestamp = display.timestamp
            gamepad.poll(session)
            world.advance(dt, session: session)
            AudioDirector.shared.update(speed: session.speedKPH, rpm: session.engineRPM, boosting: session.input.nitro,
                                        running: session.phase == .driving && !session.isPaused,
                                        soundEnabled: session.soundEnabled,
                                        musicEnabled: session.musicEnabled)
        }

        deinit {
            displayLink?.invalidate()
        }
    }
}
