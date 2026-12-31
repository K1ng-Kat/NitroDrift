import SwiftUI
import UIKit
import SceneKit

/// Scene creation and preparation overlap the menu. The main thread owns
/// session changes, input and simulation after the detached world is ready.
struct GameSceneView: UIViewRepresentable {
    let session: GameSession

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = UIColor(red: 0.01, green: 0.02, blue: 0.04, alpha: 1)
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.isJitteringEnabled = false
        context.coordinator.load(into: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.stop()
        view.isPlaying = false
        view.rendersContinuously = false
        view.technique = nil
        view.scene = nil
    }

    final class Coordinator: NSObject {
        let session: GameSession
        private let gamepad = RacingGamepad()
        private var world: DrivingWorld?
        private weak var view: SCNView?
        private var roadReference: SCNNode?
        private var configuredNight: Bool?
        private var refractionActive = false
        private var recordingActive = false
        private var filmAttached = false
        private var displayLink: CADisplayLink?
        private var previousTimestamp: CFTimeInterval = 0
        private var previousMirror: CFTimeInterval = 0
        private var lastAuxiliaryFrame = -1
        private var lastAuxiliaryTime: CFTimeInterval = 0
        private var sampleTime: CFTimeInterval = 0
        private var sampleFrames = 0
        private var pendingDrive: (token: Int, before: Int, since: CFTimeInterval)?
        private var target = 0
        private var activeDrive = false
        private var paused = false
        private var highFrameRate = false
        private var pressure = 0
        private var lowPower = false
        private var quality: GraphicsQuality?
        private var viewport = CGSize.zero
        private var budget = FrameBudget()

        init(session: GameSession) { self.session = session }

        func load(into view: SCNView) {
            self.view = view
            let style = session.carStyle
            let paint = session.paint
            let time = session.timeOfDay
            let preset = session.graphicsQuality
            let weather = session.weather
            InstancedMesh.prewarm()
            AudioDirector.shared.prepare()
            // Once SwiftUI has had a chance to lay out the view, prepare the
            // drawable and film passes while the worker is building the city.
            // Recheck both below in case options changed during launch.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.view === view else { return }
                self.refreshBudget(view, now: CACurrentMediaTime(), force: true)
                self.configureFilm(view, world: nil)
            }
            // No view, input, observed session or live nodes cross this boundary.
            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak view] in
                let built = autoreleasepool {
                    DrivingWorld(style: style, paint: paint, time: time, quality: preset, weather: weather)
                }
                SCNTransaction.flush()
                DispatchQueue.main.async { [weak self, weak view] in
                    guard let self, let view, self.view === view else { return }
                    self.refreshBudget(view, now: CACurrentMediaTime(), force: true)
                    self.configureFilm(view, world: built)
                    // Allocate the final wet material bindings before preparation
                    // so the dry variant isn't compiled first on a rainy launch.
                    if weather == .rain, let queue = view.commandQueue {
                        built.prepareRoad(pixels: self.pixelSize(view), queue: queue)
                    }
                    view.prepare([built.scene]) { [weak self, weak view] _ in
                        DispatchQueue.main.async { [weak self, weak view] in
                            guard let self, let view, self.view === view else { return }
                            self.attach(built, to: view)
                        }
                    }
                }
            }
        }

        private func attach(_ world: DrivingWorld, to view: SCNView) {
            self.world = world
            refreshBudget(view, now: CACurrentMediaTime(), force: true)
            configureFilm(view, world: world)
            stageFrame(world, in: view, now: CACurrentMediaTime())
            view.scene = world.scene
            view.pointOfView = world.pointOfView
            // Camera, traffic and the scene clock already animate the view.
            // Let SceneKit skip identical frames between display ticks.
            view.rendersContinuously = false
            view.isPlaying = true
            start()
        }

        /// A warm menu has already drawn frames, but they have the orbit pose.
        /// Submit the reset car, chase pose and its reflection together. Do not
        /// step the clock, move traffic or consume a held pedal during load.
        private func stageFrame(_ world: DrivingWorld, in view: SCNView, now: CFTimeInterval) {
            let before = world.renderedFrames
            if session.phase == .driving && !session.isDriveReady {
                pendingDrive = (session.resetToken, before, now)
            }
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            world.advance(0, session: session, stageOnly: true)
            SCNTransaction.commit()
            if let queue = view.commandQueue {
                if session.timeOfDay == .night { world.uploadVehicleLights(queue: queue) }
                if session.weather == .rain {
                    world.reflectRoad(from: world.pointOfView, pixels: pixelSize(view), queue: queue)
                    previousMirror = now
                }
                lastAuxiliaryFrame = before
                lastAuxiliaryTime = now
            }
            view.setNeedsDisplay()
        }

        private func configureFilm(_ view: SCNView, world: DrivingWorld?) {
            let useRefraction = session.graphicsQuality == .ultra
                && session.weather == .rain && session.screenRefractionEnabled
            let night = session.timeOfDay == .night
            let captured: Bool
            if #available(iOS 18.4, *) {
                captured = view.traitCollection.sceneCaptureState == .active
            } else {
                captured = view.window?.screen.isCaptured ?? false
            }
            if configuredNight != night || refractionActive != useRefraction || recordingActive != captured {
                view.technique = ScreenSpaceWater.makeTechnique(night: night, refraction: useRefraction,
                                                                recording: captured)
                configuredNight = night
                refractionActive = useRefraction
                recordingActive = captured
                filmAttached = false
            }
            guard !filmAttached, let world else { return }
            filmAttached = true
            world.film.recording = captured
            roadReference?.removeFromParentNode()
            if refractionActive && view.technique != nil {
                let grid = roadReference ?? ScreenSpaceWater.referenceGrid()
                roadReference = grid
                world.scene.rootNode.addChildNode(grid)
            }
        }

        private func start() {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            displayLink = link
            setCadence(target)
            link.add(to: .main, forMode: .common)
            NotificationCenter.default.addObserver(self, selector: #selector(suspend),
                name: UIApplication.willResignActiveNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(resume),
                name: UIApplication.didBecomeActiveNotification, object: nil)
            if UIApplication.shared.applicationState != .active { suspend() }
        }

        @objc private func suspend() {
            Career.shared.flush()
            displayLink?.isPaused = true
            previousTimestamp = 0
            view?.isPlaying = false
            view?.rendersContinuously = false
            session.input.clear()
        }

        @objc private func resume() {
            previousTimestamp = 0
            sampleTime = 0
            view?.isPlaying = true
            displayLink?.isPaused = false
        }

        func stop() {
            NotificationCenter.default.removeObserver(self)
            displayLink?.invalidate()
            displayLink = nil
            roadReference?.removeFromParentNode()
            world = nil
            view = nil
        }

        private func pixelSize(_ view: SCNView) -> CGSize {
            let scale = view.contentScaleFactor
            return CGSize(width: (view.bounds.width * scale).rounded(),
                          height: (view.bounds.height * scale).rounded())
        }

        private func setCadence(_ hz: Int) {
            // Match the simulation clock to SceneKit. ProMotion can step
            // down between 120 and 60 when a frame takes longer to draw.
            displayLink?.preferredFrameRateRange = CAFrameRateRange(
                minimum: Float(min(60, hz)), maximum: Float(hz), preferred: Float(hz))
        }

        private func refreshBudget(_ view: SCNView, now: Double, force: Bool = false) {
            let driving = session.phase == .driving && !session.isPaused
            let preset = session.graphicsQuality
            let elapsed = now - sampleTime
            // Resolve a missed launch budget in the first few seconds instead
            // of spending six seconds stepping down at the cruising cadence.
            let menu = session.phase == .menu
            let interval = menu || (driving && session.raceElapsed < 3) ? 0.75 : 2.0
            let changed = quality != preset || viewport != view.bounds.size || activeDrive != driving
                || highFrameRate != session.highFrameRateEnabled || paused != session.isPaused
            guard force || changed || elapsed >= interval || sampleTime == 0 else { return }
            let rendered = world?.renderedFrames ?? 0
            let process = ProcessInfo.processInfo
            let thermal = process.thermalState
            lowPower = process.isLowPowerModeEnabled
            pressure = thermal == .critical ? 3 : thermal == .serious ? 2 : (thermal == .fair || lowPower ? 1 : 0)
            highFrameRate = session.highFrameRateEnabled
            let screen = view.window?.windowScene?.screen
            let hz = FrameBudget.targetFPS(highFrameRate: highFrameRate,
                                           displayMaximum: screen?.maximumFramesPerSecond ?? 60,
                                           driving: driving, paused: session.isPaused,
                                           lowPower: lowPower, pressure: pressure)
            if preset != quality {
                // The film pass already filters edges. Avoid a second 4x resolve.
                view.antialiasingMode = preset == .balanced ? .none : .multisampling2X
                quality = preset
                budget = FrameBudget()
            }
            let valid = !force && !changed && sampleTime > 0 && target == hz && elapsed >= interval
                && (driving ? session.isDriveReady : sampleFrames > 0)
            let fps = valid ? Double(rendered - sampleFrames) / elapsed : 0
            if session.showFPS && driving && valid { session.frameRate = Int(fps.rounded()) }
            budget.observe(fps: fps, target: hz, now: now, minimum: pressure, driving: driving, menu: menu)
            sampleFrames = rendered
            sampleTime = now
            activeDrive = driving
            paused = session.isPaused
            if viewport != view.bounds.size { previousMirror = 0 }
            viewport = view.bounds.size
            if view.preferredFramesPerSecond != hz { view.preferredFramesPerSecond = hz }
            if target != hz { setCadence(hz) }
            target = hz
            let native = screen?.scale ?? view.traitCollection.displayScale
            let pixels: Double = preset == .ultra ? 2_200_000 : preset == .cinematic ? 1_600_000 : 1_080_000
            let scale = budget.scale(width: Double(viewport.width), height: Double(viewport.height),
                                     native: Double(native), pixels: pixels)
            if scale > 0 && abs(view.contentScaleFactor - CGFloat(scale)) > 0.001 {
                view.contentScaleFactor = CGFloat(scale)
                previousMirror = 0
            }
        }

        @objc private func tick(_ display: CADisplayLink) {
            guard let view, let world else { return }
            let now = display.timestamp
            var dt = previousTimestamp > 0 ? now - previousTimestamp : 1.0 / Double(max(1, target))
            previousTimestamp = now
            refreshBudget(view, now: now)
            configureFilm(view, world: world)
            if activeDrive && !session.isDriveReady {
                guard let pending = pendingDrive, pending.token == session.resetToken else {
                    stageFrame(world, in: view, now: now)
                    return
                }
                // Only the main camera's pose pass acknowledges new frames.
                // Allow a missing/failed custom Metal pass to fall back to
                // SceneKit instead of permanently locking out the controls.
                let drawn = world.renderedFrames
                guard drawn > pending.before || view.technique == nil ||
                      !world.hasFrameCounter || now - pending.since >= 4 else { return }
                pendingDrive = nil
                sampleFrames = drawn
                sampleTime = now
                // The staged image already contains the stationary car's
                // light grid and chase reflection, regardless of compile time.
                lastAuxiliaryFrame = drawn
                lastAuxiliaryTime = now
                dt = 1.0 / Double(target)
                session.isDriveReady = true
            }
            gamepad.poll(session)
            world.advance(dt, session: session)
            // A busy renderer can miss display ticks. Do not queue several
            // mirrors or recording pairs for one displayed image.
            let drawn = world.renderedFrames
            if drawn != lastAuxiliaryFrame || now - lastAuxiliaryTime >= 0.10,
               let queue = view.commandQueue {
                lastAuxiliaryFrame = drawn
                lastAuxiliaryTime = now
                if session.timeOfDay == .night { world.uploadVehicleLights(queue: queue) }
                let pixels = pixelSize(view)
                if session.weather == .rain {
                    let moving = activeDrive && (session.speedKPH > 1 || abs(session.input.analogSteering) > 0.05
                        || session.input.left || session.input.right)
                    if moving || now - previousMirror >= 1.0 / 16 {
                        world.reflectRoad(from: world.pointOfView, pixels: pixels, queue: queue)
                        previousMirror = now
                    }
                } else { previousMirror = 0 }
                if world.film.recording { world.renderExposure(pixels: pixels, queue: queue) }
            }
            AudioDirector.shared.update(speed: session.speedKPH, rpm: session.engineRPM, boosting: session.input.nitro,
                                        running: activeDrive, soundEnabled: session.soundEnabled,
                                        musicEnabled: session.musicEnabled, engineVolume: Float(session.engineVolume),
                                        musicVolume: Float(session.musicVolume))
        }

        deinit { displayLink?.invalidate() }
    }
}
