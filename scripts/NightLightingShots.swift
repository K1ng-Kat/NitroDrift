// Compiled into the CI simulator build only. The live probes exercise the
// HUD and Settings. The separate scene captures use the same city without UI.
import UIKit
import SceneKit

enum NightLightingShots {
    static var started: CFTimeInterval = 0

    /// Leave each live view on screen until simctl has taken its screenshot.
    static func controls(_ session: GameSession, world: DrivingWorld, view: SCNView, link: CADisplayLink) {
        let directory = URL.documentsDirectory
        func mark(_ name: String) {
            try! Data([1]).write(to: directory.appending(path: name), options: .atomic)
        }
        func seen(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: directory.appending(path: name).path)
        }
        func brakePedal(_ node: UIView) -> RacingTouchControl? {
            if let pedal = node as? RacingTouchControl, pedal.accessibilityLabel == "Brake, hold to reverse" {
                return pedal
            }
            for child in node.subviews {
                if let pedal = brakePedal(child) { return pedal }
            }
            return nil
        }
        // Validate turn prompts through the seam between two laps.
        let loop = CustomCourse.featured[1].route
        var laps = CourseRace(course: loop, prior: nil, day: 1)
        for i in 0..<loop.count {
            precondition(laps.lap == 1 + i / loop.gates.count)
            precondition(laps.next == CustomCourse.point(loop.gates[i % loop.gates.count]))
            if i == loop.count - 1 { precondition(laps.turn == nil) }
            else { precondition(laps.turn == "arrow.turn.up.right") }
            _ = laps.pass(Double(i + 1))
        }
        precondition(laps.complete && laps.next == nil && laps.splits.count == loop.count)
        session.phase = .settings
        session.setHighFrameRate(false)
        precondition(!GameSession().highFrameRateEnabled)
        session.setHighFrameRate(true)
        precondition(GameSession().highFrameRateEnabled)
        session.easyDrive = false
        var pedal: RacingTouchControl?
        let gpEntry = GPEntry(cup: .neon, tier: .club)
        let sprint = gpEntry.cup.stages[0].course
        var oldPB: Double?
        var oldGhost: Data?
        var stage = 0
        var stopZ = 0.0
        var driveStart = 0.0
        var menuStart = 0.0
        let probe = Timer(timeInterval: 0.1, repeats: true) { timer in
            guard let window = view.window else { return }
            switch stage {
            case 0 where world.renderedFrames >= 3:
                mark("settings-ready")
                stage = 1
            case 1 where seen("settings-seen"):
                session.phase = .menu
                menuStart = CACurrentMediaTime()
                stage = -1
            case -1 where CACurrentMediaTime() - menuStart >= 2.5:
                session.start(.freeRide)
                driveStart = CACurrentMediaTime()
                session.input.gas = true
                stage = 2
            case 2 where session.speedKPH >= 12:
                precondition(session.isDriveReady)
                guard let button = brakePedal(window) else { return }
                let maxHz = window.windowScene?.screen.maximumFramesPerSecond ?? 60
                let target = view.preferredFramesPerSecond
                precondition(target == 30 || target == min(120, maxHz))
                precondition(link.preferredFrameRateRange.preferred == Float(target))
                NSLog("ND-PERF 120 FPS enabled, display %d Hz, target %d FPS", maxHz, target)
                session.input.gas = false
                pedal = button
                button.holdForProbe()
                precondition(session.input.brake)
                stage = 3
            case 3 where session.gear < 0:
                stopZ = session.playerZ
                stage = 4
            case 4 where session.playerZ > stopZ + 4 && session.speedKPH > 6:
                guard pedal?.accessibilityLabel == "REVERSE" else { return }
                precondition(session.input.brake && session.gear == -1)
                mark("reverse-ready")
                stage = 5
            case 5 where seen("reverse-seen"):
                pedal?.release()
                precondition(!session.input.brake)
                session.input.gas = true
                stage = 6
            case 6 where session.gear == 1 && session.speedKPH >= 12:
                NSLog("ND-PERF PASS held brake moved the car backwards, gas returned to forward")
                session.input.gas = false
                stopZ = session.playerZ
                session.setMapOpen(true)
                precondition(session.isMapOpen && !session.isPaused)
                session.navigate(to: StreetPoint(CitySite.skybridge), name: CitySite.skybridge.name)
                precondition((session.route?.meters ?? 0) > 300)
                mark("map-ready")
                stage = 7
            case 7 where seen("map-seen"):
                precondition(session.playerZ < stopZ)
                session.setMapOpen(false)
                precondition(!session.isMapOpen && session.phase == .driving)
                session.start(.circuit)
                stage = 8
            case 8 where session.isDriveReady:
                session.setMapOpen(true)
                precondition(session.raceCheckpoint == 0 && session.isMapOpen)
                link.isPaused = true
                mark("mapgate-ready")
                stage = 9
            case 9 where seen("mapgate-seen"):
                link.isPaused = false
                session.setMapOpen(false)
                session.goToMenu()
                session.phase = .garage
                mark("garage-ready")
                stage = 10
            case 10 where seen("garage-seen"):
                session.setPaint(.amber)
                GarageStyle.shared.tab = .style
                GarageStyle.shared.set(GarageLook(rims: .gold, neon: .cyan, wing: .race, finish: .gloss), for: session.carStyle)
                precondition(GarageStyle().look(for: .street).wing == .race)
                let initial = session.cash
                let price = session.handlingPrice()
                precondition(session.buyHandling() && session.cash == initial - price)
                let saved = GameSession()
                precondition(saved.paint == .amber && saved.handlingLevel == session.handlingLevel)
                mark("custom-ready")
                stage = 11
            case 11 where seen("custom-seen"):
                let garage = GarageStyle.shared
                garage.tab = .wraps
                session.setPaint(.midnight)
                var look = garage.look(for: session.carStyle)
                look.wrap = .slash
                look.accent = .cyan
                garage.set(look, for: session.carStyle)
                garage.save(slot: 0, for: session.carStyle, paint: session.paint)
                precondition(GarageStyle().preset(slot: 0, for: .street)?.look == look)
                mark("wraps-ready")
                stage = 111
            case 111 where seen("wraps-seen"):
                var look = GarageStyle.shared.look(for: session.carStyle)
                look.plate = GarageLook.Plate("SHIFT", theme: .pulse)
                GarageStyle.shared.set(look, for: session.carStyle)
                GarageStyle.shared.tab = .plates
                precondition(GarageStyle().look(for: session.carStyle).plate == look.plate)
                mark("plates-ready")
                stage = 112
            case 112 where seen("plates-seen"):
                session.phase = .levels
                precondition(!session.unlocked(StreetLevel.all[1]))
                mark("levels-ready")
                stage = 12
            case 12 where seen("levels-seen"):
                session.startLevel(StreetLevel.all[0])
                session.input.gas = true
                stage = 13
            case 13 where session.speedKPH > 30:
                link.isPaused = true
                mark("challenge-ready")
                stage = 14
            case 14 where seen("challenge-seen"):
                link.isPaused = false
                stage = 141
            case 141 where session.raceResult != nil:
                precondition(session.raceResult?.won == true && GameSession().unlocked(StreetLevel.all[1]))
                mark("cleared-ready")
                stage = 15
            case 15 where seen("cleared-seen"):
                precondition(PersonalGhost.hasRecord(.series, level: 1))
                session.goToMenu()
                session.phase = .levels
                mark("medals-ready")
                stage = 151
            case 151 where seen("medals-seen"):
                session.ghostEnabled = true
                session.startLevel(StreetLevel.all[0])
                stage = 152
            case 152 where session.raceElapsed > 2.3:
                link.isPaused = true
                precondition(world.scene.rootNode.childNode(withName: "personal-best-ghost", recursively: false)?.isHidden == false)
                mark("ghost-ready")
                stage = 153
            case 153 where seen("ghost-seen"):
                link.isPaused = false
                session.goToMenu()
                session.resetCar()
                mark("home-ready")
                stage = 16
            case 16 where seen("home-seen"):
                session.phase = .career
                mark("career-ready")
                stage = 17
            case 17 where seen("career-seen"):
                session.phase = .events
                mark("events-ready")
                stage = 18
            case 18 where seen("events-seen"):
                session.phase = .dispatch
                mark("dispatch-ready")
                stage = 181
            case 181 where seen("dispatch-seen"):
                session.accept(DeliveryJob.all[0])
                session.input.gas = true
                stage = 182
            case 182 where session.raceElapsed > 2.2:
                link.isPaused = true
                precondition(session.delivery?.pickup == true)
                precondition(world.scene.rootNode.childNode(withName: "delivery-marker", recursively: false)?.isHidden == false)
                mark("pickup-ready")
                stage = 183
            case 183 where seen("pickup-seen"):
                link.isPaused = false
                stage = 184
            case 184 where session.delivery?.pickup == false:
                link.isPaused = true
                mark("delivery-ready")
                stage = 185
            case 185 where seen("delivery-seen"):
                link.isPaused = false
                stage = 186
            case 186 where session.delivery == nil:
                link.isPaused = true
                precondition(GameSession().deliveryRecords["rush"]?.deliveries == 1)
                mark("paid-ready")
                stage = 187
            case 187 where seen("paid-seen"):
                session.openDispatch()
                session.accept(DeliveryJob.all.last!)
                session.openDispatch()
                precondition(session.isPaused && session.delivery?.job.id == "loop")
                mark("relay-ready")
                stage = 188
            case 188 where seen("relay-seen"):
                session.cancelDelivery()
                precondition(session.delivery == nil)
                link.isPaused = false
                session.goToMenu()
                session.start(.tour)
                session.input.gas = true
                stage = 19
            case 19 where session.sitesPassed == 1:
                precondition(session.currentSite == .prism)
                session.showFPS = true
                stage = 20
            case 20 where session.sitesPassed == 2:
                precondition(session.currentSite == .skybridge)
                session.showFPS = false
                link.isPaused = true
                mark("tour-ready")
                stage = 21
            case 21 where seen("tour-seen"):
                link.isPaused = false
                session.togglePause()
                session.photoMode = true
                mark("photo-ready")
                stage = 22
            case 22 where seen("photo-seen"):
                session.goToMenu()
                session.phase = .lab
                mark("lab-ready")
                stage = 23
            case 23 where seen("lab-seen"):
                session.phase = .events
                let demo = CustomCourse(code: "ND1-D2B2B5F5F6")!
                session.courseBook.pin(demo)
                session.courseBook.draft = demo
                precondition(GameSession().courseBook.draft == demo)
                stage = 24
            case 24:
                session.phase = .lab
                mark("editor-ready")
                stage = 25
            case 25 where seen("editor-seen"):
                session.runCourse(CustomCourse.featured[1].route)
                session.setMapOpen(true)
                mark("labmap-ready")
                stage = 26
            case 26 where seen("labmap-seen"):
                session.resetCar()
                precondition(session.courseRace?.splits.isEmpty == true && session.raceElapsed == 0)
                let last = CustomCourse.featured[0].route
                session.runCourse(last)
                let available = session.cash
                // Miss the final gate by one tick. No rewards or recording.
                for i in 0..<last.count {
                    let point = CustomCourse.point(last.gates[i])
                    session.raceElapsed = i < last.count - 1 ? Double(i + 1) : Double(last.seconds) + 0.01
                    session.observeCourse(x: point.x, z: point.z)
                }
                session.checkCourseTimeout()
                precondition(session.raceResult?.won == false && session.cash == available)
                precondition(session.courseBook.best(last) == nil)
                session.runCourse(last)
                session.input.gas = true
                stage = 27
            case 27 where session.courseRace?.splits.count == 1:
                link.isPaused = true
                mark("labgate-ready")
                stage = 28
            case 28 where seen("labgate-seen"):
                link.isPaused = false
                stage = 29
            case 29 where session.raceResult != nil:
                let code = CustomCourse.featured[0].route
                precondition(session.raceResult?.won == true && session.courseRace?.splits.count == 3)
                precondition(GameSession().courseBook.best(code)?.total == session.raceElapsed)
                precondition(UserDefaults.standard.data(forKey: CourseBook.ghostKey(code.code)) != nil)
                mark("labfinish-ready")
                stage = 30
            case 30 where seen("labfinish-seen"):
                session.goToMenu()
                session.showLegendForProbe()
                session.phase = .levels
                mark("legend-ready")
                stage = 31
            case 31 where seen("legend-seen"):
                session.startLevel(StreetLevel.all[24])
                session.input.gas = true
                session.input.nitro = true
                stage = 32
            case 32 where session.speedKPH > 70:
                link.isPaused = true
                mark("combo-ready")
                stage = 33
            case 33 where seen("combo-seen"):
                link.isPaused = false
                session.goToMenu()
                session.start(.freeRide)
                session.input.gas = true
                session.input.nitro = true
                stage = 34
            case 34 where (session.skillBanner?.score ?? 0) > 0 && session.toast == nil:
                link.isPaused = true
                session.input.gas = false
                session.input.nitro = false
                session.input.brake = true
                mark("chain-ready")
                stage = 35
            case 35 where seen("chain-seen"):
                link.isPaused = false
                stage = 36
            case 36 where (session.skillBanner?.payout ?? 0) > 0:
                link.isPaused = true
                precondition(UserDefaults.standard.integer(forKey: "skills.count") > 0)
                mark("banked-ready")
                stage = 37
            case 37 where seen("banked-seen"):
                session.goToMenu()
                link.isPaused = false
                UserDefaults.standard.set(true, forKey: "probe.stats")
                session.phase = .career
                mark("stats-ready")
                stage = 38
            case 38 where seen("stats-seen"):
                UserDefaults.standard.set(1, forKey: "probe.settingsTab")
                session.phase = .settings
                mark("assists-ready")
                stage = 39
            case 39 where seen("assists-seen"):
                UserDefaults.standard.removeObject(forKey: "probe.stats")
                UserDefaults.standard.removeObject(forKey: "probe.settingsTab")
                NSLog("ND-PERF PASS skills, plates, saved route, reset, three live checkpoints, time and ghost, Legend objectives")
                oldPB = session.courseBook.best(sprint)?.total
                oldGhost = UserDefaults.standard.data(forKey: CourseBook.ghostKey(sprint.code))
                session.phase = .cup
                session.cupBook.choose(GPEntry(cup: .crown, tier: .elite))
                mark("cups-ready")
                stage = 40
            case 40 where seen("cups-seen"):
                session.beginCup(gpEntry)
                session.input.gas = true
                session.input.nitro = true
                stage = 41
            case 41 where session.isDriveReady && session.startLights == 2:
                precondition(session.raceElapsed == 0 && session.racePosition == 4 && session.speedKPH == 0)
                link.isPaused = true
                mark("grid-ready")
                stage = 42
            case 42 where seen("grid-seen"):
                link.isPaused = false
                stage = 43
            case 43 where session.playerZ < -90:
                link.isPaused = true
                mark("arch-ready")
                stage = 44
            case 44 where seen("arch-seen"):
                link.isPaused = false
                stage = 45
            case 45 where session.playerZ < -389:
                link.isPaused = true
                mark("gpfinish-ready")
                stage = 46
            case 46 where seen("gpfinish-seen"):
                link.isPaused = false
                stage = 47
            case 47 where session.raceResult != nil:
                precondition(session.raceResult?.won == true && session.racePosition == 1)
                precondition(GameSession().cupBook.table(gpEntry).rounds.count == 1)
                precondition(oldPB == session.courseBook.best(sprint)?.total)
                precondition(oldGhost == UserDefaults.standard.data(forKey: CourseBook.ghostKey(sprint.code)))
                mark("scores-ready")
                stage = 48
            case 48 where seen("scores-seen"):
                session.leaveGrid()
                precondition(session.phase == .cup && session.cupRace == nil)
                mark("resume-ready")
                stage = 49
            case 49 where seen("resume-seen"):
                session.beginCup(gpEntry)
                session.resetCar()
                precondition(session.cupRace?.round == 1 && session.startLights == 3)
                session.togglePause()
                world.advance(0.05, session: session)
                precondition(session.cupRace?.lights == 3)
                session.togglePause()
                session.input.gas = true
                stage = 50
            case 50 where session.raceElapsed > 6:
                link.isPaused = true
                session.setMapOpen(true)
                mark("gpmap-ready")
                stage = 51
            case 51 where seen("gpmap-seen"):
                session.setMapOpen(false)
                link.isPaused = false
                stage = 52
            case 52 where session.playerZ < -237:
                link.isPaused = true
                mark("gpturn-ready")
                stage = 53
            case 53 where seen("gpturn-seen"):
                link.isPaused = false
                // Inject ordered gate crossings for the last two classifications.
                for n in 1...2 {
                    if n == 2 { session.beginCup(gpEntry) }
                    let course = gpEntry.cup.stages[n].course
                    for i in 0..<course.count {
                        let p = CustomCourse.point(course.gates[i % course.gates.count])
                        session.raceElapsed = Double(i + 1) * 7
                        session.observeCourse(x: p.x, z: p.z)
                    }
                    precondition(session.raceResult?.won == true)
                }
                precondition(session.cupRace?.newWrap == "Strobe" && GameSession().cupBook.gold(.neon))
                mark("podium-ready")
                stage = 54
            case 54 where seen("podium-seen"):
                session.goToMenu()
                session.phase = .garage
                var look = GarageStyle.shared.look(for: session.carStyle)
                look.wrap = .strobe
                look.accent = .cyan
                GarageStyle.shared.set(look, for: session.carStyle)
                GarageStyle.shared.tab = .wraps
                mark("prize-ready")
                stage = 55
            case 55 where seen("prize-seen"):
                session.raceRivals(loop, tier: .pro)
                session.input.gas = true
                stage = 56
            case 56 where session.raceElapsed > 2.3:
                link.isPaused = true
                mark("rivals-ready")
                stage = 57
            case 57 where seen("rivals-seen"):
                let saved = session.cash
                session.raceElapsed = Double(loop.seconds) + 0.1
                session.checkCourseTimeout()
                precondition(session.raceResult?.won == false && session.cash == saved)
                precondition(session.cupBook.table(gpEntry).rounds.count == 3)
                link.isPaused = false
                mark("gptimeout-ready")
                stage = 58
            case 58 where seen("gptimeout-seen"):
                session.leaveGrid()
                precondition(session.phase == .lab && session.courseBook.draft == loop)
                session.start(.freeRide)
                precondition(session.courseRace == nil && session.cupRace == nil && session.startLights == 0)
                stage = 59
            case 59 where session.isDriveReady:
                mark("gpreturn-ready")
                stage = 60
            case 60 where seen("gpreturn-seen"):
                NSLog("ND-PERF PASS grid, race, finish, PB/ghost isolation, standings, reset, pause, unlock, rivals and Free Ride")
                timer.invalidate()
                NSLog("ND-PERF PASS navigation, garage, wraps, medals, ghost, career, delivery, tour and photo mode")
                mark("controls-done")
            case 2 where driveStart > 0 && session.isDriveReady:
                NSLog("ND-PERF warm Free Ride ready within %.3fs", CACurrentMediaTime() - driveStart)
                driveStart = 0
            default: break
            }
        }
        RunLoop.main.add(probe, forMode: .common)
    }

    // Only the disposable CI build has this probe. Count SCNView frames in
    // real time rather than inferring performance from simulated steps.
    static func drive(_ host: GameSceneView.Coordinator, world: DrivingWorld, view: SCNView) {
        let session = host.session
        precondition(session.highFrameRateEnabled, "120 FPS preference lost on relaunch")
        let maxHz = min(120, view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        let directory = URL.documentsDirectory
        var first: Double?
        var last = 0.0
        var count = 0
        var maxSpeed = 0
        var maxRoll: Float = 0
        var logged = 0
        var samples: [String] = []
        var early = 0
        var lateStart = 0
        var earlyTime = 0.0
        var lateTime = 0.0
        func report(_ message: String) {
            samples.append(message)
            NSLog("ND-PERF %@", message)
            try? samples.joined(separator: "\n").write(to: directory.appending(path: "drive.txt"),
                                                        atomically: true, encoding: .utf8)
        }
        report(String(format: "scene ready %.3fs", CACurrentMediaTime() - started))
        session.input.gas = true
        let probe = Timer(timeInterval: 0.10, repeats: true) { timer in
            let total = world.renderedFrames
            guard total > 0 else { return }
            let now = CACurrentMediaTime()
            if first == nil {
                first = now
                report(String(format: "first SCNView frame within %.3fs  viewport %.0fx%.0f",
                              now - started, Double(view.bounds.width), Double(view.bounds.height)))
                try? Data([1]).write(to: directory.appending(path: "drive-start"), options: .atomic)
            }
            let time = now - (first ?? now)
            maxSpeed = max(maxSpeed, session.speedKPH)
            maxRoll = max(maxRoll, abs(world.pointOfView.simdWorldRight.y))
            session.input.gas = true
            let phase = time.truncatingRemainder(dividingBy: 14)
            session.input.right = phase > 3.0 && phase < 3.22
            session.input.left = phase > 5.0 && phase < 5.22
            guard time - last >= 10 else { return }
            let fps = Double(total - count) / (time - last)
            report(String(format: "%.1f seconds  %.2f unique frames/s  %d frames  scale %.3f  %d km/h  roll %.6f",
                          time, fps, total, Double(view.contentScaleFactor), session.speedKPH, Double(maxRoll)))
            precondition(total > count && maxRoll < 0.001)
            precondition(fps <= Double(maxHz + 2), "Counted repeated draws as game frames")
            last = time
            count = total
            logged += 1
            if logged == 2 { early = total; earlyTime = time }
            if logged == 6 { lateStart = total; lateTime = time }
            if logged >= 8 {
                report(String(format: "first 20s %.2f fps   last 20s %.2f fps",
                       Double(early) / earlyTime, Double(total - lateStart) / (time - lateTime)))
                timer.invalidate()
                precondition(maxSpeed > 20, "Car did not accelerate")
                report("PASS sustained drive, maximum speed \(maxSpeed) km/h")
                try? Data([1]).write(to: directory.appending(path: "drive-done"), options: .atomic)
            }
        }
        RunLoop.main.add(probe, forMode: .common)
    }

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
        take("plateGT", SCNVector3(0.33,0.91,38.6), SCNVector3(0,0.62,37.1))
        take("lanterns", SCNVector3(-300, 2.45, -12), SCNVector3(-300, 6, -65))
        take("metro", SCNVector3(150, 2.45, -213), SCNVector3(150, 13, -253))
        take("port", SCNVector3(300, 2.45, 165), SCNVector3(300, 9, 121))
        take("wheel", SCNVector3(0, 2.45, -80), SCNVector3(0, 26, -123))
        for site in CitySite.allCases {
            let x = Float(site.x), z = Float(site.z)
            take("site-\(site.rawValue)", SCNVector3(x, 2.45, z+42), SCNVector3(x, 6, z))
        }
        take("perimeter", SCNVector3(0, 2.45, -478), SCNVector3(0, 2, -500))
        take("perimeterTurn", SCNVector3(-5, 2.45, -493), SCNVector3(8, 2, -500))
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
        take("plateApex", SCNVector3(0.33,0.91,38.6), SCNVector3(0,0.62,37.1))
        test.carStyle = .hyper
        take("vortex")
        take("plateVortex", SCNVector3(0.33,0.91,38.6), SCNVector3(0,0.62,37.1))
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
        test.phase = .menu
        for _ in 0..<36 {
            world.advance(0.05, session: test)
            precondition(abs(world.pointOfView.simdWorldRight.y) < 0.001)
        }
        take("menu")
        test.phase = .garage
        for _ in 0..<36 {
            world.advance(0.05, session: test)
            precondition(abs(world.pointOfView.simdWorldRight.y) < 0.001)
        }
        take("garage")
        test.weather = .dry
        test.start(.freeRide)
        world.advance(1.0 / 60, session: test)
        verifyChase()
        take("reset", dt: nil)
        for _ in 0..<36 { world.advance(0.05, session: test) }
        // The gamepad left trigger must override Easy Drive. Reverse travel
        // earns no sprint distance, and releasing restores automatic gas.
        test.easyDrive = true
        test.start(.sprint)
        test.input.analogBrake = 0.8
        for _ in 0..<240 { world.advance(1.0 / 120, session: test) }
        precondition(test.gear == -1 && test.speedKPH > 0 && car.position.z > 37)
        precondition(test.sprintDistance == 0)
        verifyChase()
        take("reverseTrigger", dt: nil)
        test.input.analogBrake = 0
        for _ in 0..<240 { world.advance(1.0 / 120, session: test) }
        precondition(test.gear == 1 && test.speedKPH > 0 && test.sprintDistance > 0)
        test.easyDrive = false
        test.start(.freeRide)
        for _ in 0..<36 { world.advance(0.05, session: test) }
        take("back")
    }
}
