import CoreImage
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
        context.coordinator.view = view
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-ndRainViews") {
            let test = GameSession()
            let world = context.coordinator.world
            test.graphicsQuality = .balanced
            test.weather = .dry
            test.start(.freeRide)
            for _ in 0..<36 { world.advance(0.05, session: test) }
            let probe = SCNNode()
            probe.camera = SCNCamera()
            probe.camera?.fieldOfView = 56
            probe.camera?.zNear = 0.08
            probe.camera?.zFar = 500
            let main = SCNRenderer(device: view.device, options: nil)
            main.scene = world.scene
            main.autoenablesDefaultLighting = false
            func save(_ image: UIImage, _ name: String) {
                let path = URL.documentsDirectory.appending(path: "pbr-" + name + ".png")
                try? image.pngData()?.write(to: path, options: .atomic)
            }
            func capture(_ name: String, _ time: StreetTimeOfDay, _ eye: SCNVector3? = nil,
                         _ target: SCNVector3 = SCNVector3Zero, at second: Double = 2, size: CGSize = CGSize(width: 1280, height: 640)) {
                test.timeOfDay = time
                world.advance(0.016, session: test)
                if let eye {
                    probe.position = eye
                    probe.look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
                    main.pointOfView = probe
                } else {
                    main.pointOfView = world.pointOfView
                }
                SCNTransaction.flush()
                if test.weather == .rain, let queue = main.commandQueue {
                    world.reflectRoad(from: main.pointOfView!, pixels: size, queue: queue)
                    SCNTransaction.flush()
                    if name == "chase" || name == "street" {
                        let tail = queue.makeCommandBuffer()!
                        tail.commit()
                        tail.waitUntilCompleted()
                        if let texture = world.debugMirror,
                           let im = CIImage(mtlTexture: texture, options: nil)?.oriented(.downMirrored),
                           let cg = CIContext(mtlDevice: queue.device).createCGImage(im, from: im.extent) {
                            save(UIImage(cgImage: cg), name + "-mirror")
                        }
                    }
                }
                let image = main.snapshot(atTime: second, with: size, antialiasingMode: .multisampling2X)
                save(image, name)
            }
            capture("dry", .sunset)
            test.weather = .rain
            test.graphicsQuality = .ultra
            let reference = ScreenSpaceWater.referenceGrid()
            world.scene.rootNode.addChildNode(reference)
            main.technique = ScreenSpaceWater.makeTechnique()
            capture("normal", .sunset)
            main.technique = ScreenSpaceWater.makeTechnique(debug: true)
            capture("mask", .sunset)
            reference.removeFromParentNode()
            main.technique = nil
            capture("chase", .sunset)
            capture("street", .day, SCNVector3(1.5, 1.3, 34), SCNVector3(9.4, 0.65, 24))
            test.graphicsQuality = .balanced
            capture("rings", .day, SCNVector3(2, 1.3, 32), SCNVector3(3, 0, 30.2), at: 2.12)
            capture("night", .night, SCNVector3(18, 1.4, -2), SCNVector3(31, 0.7, -8), at: 2.4)
            test.weather = .dry
            capture("back", .sunset, at: 2.9)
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
                if context.coordinator.refractionActive {
                    context.coordinator.world.scene.rootNode.addChildNode(context.coordinator.roadReference)
                }
            } else {
                context.coordinator.roadReference.removeFromParentNode()
                uiView.technique = nil
                context.coordinator.refractionActive = false
            }
        }
    }

    static func dismantleUIView(_ uiView: SCNView, coordinator: Coordinator) {
        coordinator.stop()
        coordinator.roadReference.removeFromParentNode()
        uiView.technique = nil
        uiView.isPlaying = false
    }

    final class Coordinator: NSObject {
        let session: GameSession
        let world = DrivingWorld()
        private let gamepad = RacingGamepad()
        weak var view: SCNView?
        lazy var roadReference = ScreenSpaceWater.referenceGrid()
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
            if session.weather == .rain, let view, let queue = view.commandQueue {
                let scale = view.contentScaleFactor
                let pixels = CGSize(width: (view.bounds.width * scale).rounded(),
                                    height: (view.bounds.height * scale).rounded())
                world.reflectRoad(from: world.pointOfView, pixels: pixels, queue: queue)
            }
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
