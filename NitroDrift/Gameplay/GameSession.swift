import SwiftUI
import UIKit

enum GamePhase { case menu, driving, garage, settings, events, levels, career, leaderboard, dispatch, lab, cup }

enum StreetTimeOfDay: String, CaseIterable, Identifiable {
    case sunset = "Golden Hour"
    case day = "Daylight"
    case night = "Night"
    var id: String { rawValue }
}

enum StreetWeatherMode: String, CaseIterable, Identifiable {
    case dry = "Dry"
    case rain = "Rain"
    var id: String { rawValue }
}

enum GraphicsQuality: String, CaseIterable, Identifiable {
    case ultra, cinematic, balanced
    var id: String { rawValue }
    var label: String {
        switch self {
        case .ultra: return "Ultra"
        case .cinematic: return "Cinematic"
        case .balanced: return "Balanced"
        }
    }
}
enum DriveMode: String, CaseIterable {
    case freeRide = "Free Ride"
    case cup = "Grand Prix"
    case lab = "Route Lab"
    case series = "Street Series"
    case tour = "City Tour"
    case speedTraps = "Speed Traps"
    case driftRush = "Drift Rush"
    case sprint = "Sprint"
    case circuit = "Circuit"
    case pursuit = "Hot Pursuit"
    case online = "Online Duel"
}

enum CarPaint: String, CaseIterable, Identifiable {
    case electricBlue, inferno, pearl, venom, midnight, violet
    case sunburst, amber, magenta, turquoise, steel, emerald
    var id: String { rawValue }
    var title: String {
        switch self {
        case .electricBlue: return "Electric Blue"
        case .inferno: return "Inferno Red"
        case .pearl: return "Arctic Pearl"
        case .venom: return "Venom Green"
        case .midnight: return "Stealth Black"
        case .violet: return "Neon Violet"
        case .sunburst: return "Sunburst Yellow"
        case .amber: return "Molten Orange"
        case .magenta: return "Hot Magenta"
        case .turquoise: return "Lagoon Blue"
        case .steel: return "Titanium Silver"
        case .emerald: return "Emerald Green"
        }
    }
    var color: UIColor {
        switch self {
        case .electricBlue: return UIColor(red: 0.06, green: 0.45, blue: 0.98, alpha: 1)
        case .inferno: return UIColor(red: 0.95, green: 0.10, blue: 0.19, alpha: 1)
        case .pearl: return UIColor(red: 0.91, green: 0.94, blue: 1, alpha: 1)
        case .venom: return UIColor(red: 0.22, green: 0.92, blue: 0.45, alpha: 1)
        case .midnight: return UIColor(red: 0.08, green: 0.10, blue: 0.15, alpha: 1)
        case .violet: return UIColor(red: 0.63, green: 0.27, blue: 0.98, alpha: 1)
        case .sunburst: return UIColor(red: 1, green: 0.87, blue: 0.03, alpha: 1)
        case .amber: return UIColor(red: 1, green: 0.39, blue: 0.04, alpha: 1)
        case .magenta: return UIColor(red: 0.99, green: 0.09, blue: 0.56, alpha: 1)
        case .turquoise: return UIColor(red: 0.04, green: 0.88, blue: 0.95, alpha: 1)
        case .steel: return UIColor(red: 0.54, green: 0.61, blue: 0.7, alpha: 1)
        case .emerald: return UIColor(red: 0.01, green: 0.53, blue: 0.34, alpha: 1)
        }
    }
}

enum CarStyle: Int, CaseIterable, Identifiable {
    case street, sport, hyper
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .street: return "Street GT"
        case .sport: return "Apex R"
        case .hyper: return "Vortex X"
        }
    }
    var price: Int {
        switch self {
        case .street: return 0
        case .sport: return 6500
        case .hyper: return 16000
        }
    }
    var speedBonus: Double { Double(rawValue) * 8.5 }
}

struct DriverInput {
    var left = false, right = false, gas = false, brake = false, nitro = false
    var handbrake = false
    var analogSteering = 0.0, analogThrottle = 0.0, analogBrake = 0.0
    var gamepadHandbrake = false, gamepadNitro = false
    mutating func clear() {
        left = false; right = false; gas = false; brake = false
        nitro = false; handbrake = false
        analogSteering = 0; analogThrottle = 0; analogBrake = 0
        gamepadHandbrake = false; gamepadNitro = false
    }
}

struct RaceResult: Identifiable {
    let id = UUID()
    let won: Bool
    let distance: Int
    let reward: Int
    let title: String
}

final class GameSession: ObservableObject {
    var chain = SkillChain()
    @Published var skillBanner: SkillChain.Banner?
    @Published var skillsEnabled = UserDefaults.standard.object(forKey: "skillChains") as? Bool ?? true {
        didSet { store.set(skillsEnabled, forKey: "skillChains") }
    }
    @Published var cupBook = GPBook()
    @Published var startLights = 0
    var cupRace: GPRace?
    @Published var courseBook = CourseBook()
    var selectedCourse = CustomCourse.featured[0].route
    @Published var courseRace: CourseRace?
    @Published var delivery: DeliveryRun?
    @Published var deliveryRecords: [String: DeliveryRecord] = {
        guard let saved = UserDefaults.standard.data(forKey: "dispatch.log.v1") else { return [:] }
        return (try? JSONDecoder().decode([String: DeliveryRecord].self, from: saved)) ?? [:]
    }()
    @Published var dispatchOpen = false
    @Published var ghostEnabled = UserDefaults.standard.object(forKey: "personalGhost") as? Bool ?? true {
        didSet { store.set(ghostEnabled, forKey: "personalGhost") }
    }
    private(set) var previousBest: Double?
    @Published var pin: StreetPoint?
    @Published var route: StreetRoute?
    @Published var toast: String?
    @Published var discovered = Set(UserDefaults.standard.array(forKey: "visitedCitySites") as? [Int] ?? [])
    @Published var eventTimes = UserDefaults.standard.dictionary(forKey: "streetEventTimes") as? [String: Double] ?? [:]
    @Published var sitesPassed = 0
    @Published var multiplier = 1
    @Published var rushScore = 0
    @Published var photoMode = false
    @Published var showFPS = UserDefaults.standard.bool(forKey: "showFPS") {
        didSet { store.set(showFPS, forKey: "showFPS") }
    }
    @Published var frameRate = 0
    @Published var useMPH = UserDefaults.standard.bool(forKey: "useMPH") {
        didSet { store.set(useMPH, forKey: "useMPH") }
    }
    @Published var blurEnabled = UserDefaults.standard.object(forKey: "streetMotionBlur") as? Bool ?? true {
        didSet { store.set(blurEnabled, forKey: "streetMotionBlur") }
    }
    @Published var engineVolume = UserDefaults.standard.object(forKey: "engineVolume") as? Double ?? 1 {
        didSet { store.set(engineVolume, forKey: "engineVolume") }
    }
    @Published var musicVolume = UserDefaults.standard.object(forKey: "musicVolume") as? Double ?? 1 {
        didSet { store.set(musicVolume, forKey: "musicVolume") }
    }
    var pinName = "Waypoint"
    var hideNoticeAt = 0.0
    var deliveryNotice = false
    var lastSlide = -10.0
    private var slideCount = 0
    @Published var phase: GamePhase = .menu
    @Published var isDriveReady = false
    @Published private(set) var currentLevel = StreetLevel.all[0]
    @Published private(set) var bestTimes: [String: Double]
    private var freeRideMeters = 0.0
    static let repPerRank = 400

    var levelScore: Int {
        currentLevel.progress(meters: sprintDistance, speed: speedKPH, drift: driftScore)
    }

    func unlocked(_ stage: StreetLevel) -> Bool {
        stage.id == 1 || bestTimes[String(stage.id - 1)] != nil
    }

    func startLevel(_ stage: StreetLevel) {
        guard unlocked(stage) else { return }
        currentLevel = stage
        start(.series)
    }
    @Published var mode: DriveMode = .freeRide
    @Published var speedKPH = 0
    @Published var gear = 1
    @Published var timeOfDay: StreetTimeOfDay
    @Published var weather: StreetWeatherMode
    @Published var graphicsQuality: GraphicsQuality
    @Published private(set) var highFrameRateEnabled: Bool
    @Published var screenRefractionEnabled: Bool
    @Published var engineRPM = 900
    @Published var lateralG = 0.0
    @Published var tireGrip = 0.0
    @Published var nitro = 100.0
    @Published var driftScore = 0
    @Published var cash: Int
    @Published var engineLevel: Int
    @Published var handlingLevel: Int
    @Published var brakeLevel: Int
    @Published var nitroLevel: Int
    @Published var paint: CarPaint
    @Published var carStyle: CarStyle
    @Published var ownedCarStyles: Set<Int>
    @Published var cameraMode = 0
    @Published var isPaused = false
    @Published private(set) var isMapOpen = false
    // Keep exact clock and distance for scoring. The HUD displays tenths
    // and whole metres, so identical text need not redraw at 120 Hz.
    var sprintTime = 90.0 {
        willSet {
            if (sprintTime * 10).rounded() != (newValue * 10).rounded() { objectWillChange.send() }
        }
    }
    var sprintDistance = 0.0 {
        willSet { if Int(sprintDistance) != Int(newValue) { objectWillChange.send() } }
    }
    @Published var bestSprintDistance: Int
    @Published var raceResult: RaceResult?
    @Published var hapticsEnabled: Bool
    @Published var musicEnabled: Bool
    @Published var soundEnabled: Bool
    @Published var raceCheckpoint = 0
    @Published var raceCheckpointTotal = 0
    @Published var racePosition = 1
    @Published var wantedLevel = 0
    @Published var heat = 0.0
    @Published var district = "DOWNTOWN"
    @Published var cashEarned = 0
    @Published var reputation: Int
    @Published var level: Int
    @Published var wins: Int
    @Published var bestCircuitTime: Double
    // Race timing stays at simulation frequency without invalidating the entire HUD.
    var raceElapsed = 0.0
    @Published var damage = 0.0
    @Published var policeNearby = false
    @Published var playerX = 0.0
    @Published var playerZ = 35.0
    @Published var playerHeading = 0.0
    @Published var nextGateDistance = 0
    @Published var nextGateDirection = "↑"
    @Published var handlingAssist = true
    @Published var easyDrive: Bool

    var input = DriverInput()
    var resetToken = 0
    let sprintGoal = 1600.0
    private let store = UserDefaults.standard

    init() {
        let s = UserDefaults.standard
        bestTimes = s.dictionary(forKey: "streetLevelTimes") as? [String: Double] ?? [:]
        highFrameRateEnabled = s.bool(forKey: "highFrameRateEnabled")
        timeOfDay = StreetTimeOfDay(rawValue: s.string(forKey: "streetTimeOfDay") ?? "") ?? .night
        weather = StreetWeatherMode(rawValue: s.string(forKey: "streetWeather") ?? "") ?? .dry
        graphicsQuality = GraphicsQuality(rawValue: s.string(forKey: "graphicsQuality") ?? "") ?? (ProcessInfo.processInfo.physicalMemory >= 4_000_000_000 ? .cinematic : .balanced)
        screenRefractionEnabled = s.object(forKey: "screenRefractionEnabled") as? Bool ?? true
        cash = s.object(forKey: "cash") as? Int ?? 1200
        engineLevel = s.integer(forKey: "engineLevel")
        handlingLevel = s.integer(forKey: "handlingLevel")
        brakeLevel = s.integer(forKey: "brakeLevel")
        nitroLevel = s.integer(forKey: "nitroLevel")
        bestSprintDistance = s.integer(forKey: "bestSprintDistance")
        let selected = CarStyle(rawValue: s.integer(forKey: "carStyle")) ?? .street
        carStyle = selected
        let saved = s.string(forKey: "paint.\(selected.rawValue)") ?? s.string(forKey: "paint")
        paint = CarPaint(rawValue: saved ?? "") ?? .electricBlue
        ownedCarStyles = Set((s.array(forKey: "ownedCars") as? [Int] ?? [0]) + [0])
        hapticsEnabled = s.object(forKey: "haptics") as? Bool ?? true
        soundEnabled = s.object(forKey: "soundEnabled") as? Bool ?? true
        musicEnabled = s.object(forKey: "musicEnabled") as? Bool ?? true
        reputation = s.integer(forKey: "reputation")
        level = max(1, s.integer(forKey: "level"))
        wins = s.integer(forKey: "wins")
        bestCircuitTime = s.double(forKey: "bestCircuitTime")
        handlingAssist = s.object(forKey: "handlingAssist") as? Bool ?? true
        easyDrive = s.object(forKey: "easyDrive") as? Bool ?? false
    }

    func start(_ selection: DriveMode) {
        if selection == .cup {
            guard let race = cupRace else { return }
            if let entry = race.entry, cupBook.table(entry).rounds.count != race.round { return }
            race.reset(wet: weather == .rain)
        } else { cupRace = nil }
        startLights = selection == .cup ? 3 : 0
        clearSkills()
        previousBest = selection == .series ? bestTimes[String(currentLevel.id)] : eventTimes[selection.rawValue]
        if let race = cupRace {
            previousBest = nil
            courseRace = CourseRace(course: race.course, prior: nil, day: 0)
        } else if selection == .lab {
            let best = courseBook.best(selectedCourse)
            previousBest = best?.total
            courseRace = CourseRace(course: selectedCourse, prior: best, day: CustomCourse.day())
        } else {
            courseRace = nil
        }
        dispatchOpen = false
        delivery = nil
        resetMap()
        isDriveReady = false
        mode = selection
        Career.shared.startRun()
        sitesPassed = 0
        lastSlide = -10
        slideCount = 0
        multiplier = 1
        rushScore = 0
        pin = nil
        toast = nil
        photoMode = false
        frameRate = 0
        sprintTime = Double(selection.eventDetails.time)
        if let run = courseRace { sprintTime = Double(run.course.seconds) }
        if selection == .series { sprintTime = Double(currentLevel.seconds) }
        sprintDistance = 0
        raceElapsed = 0
        speedKPH = 0
        gear = 1
        engineRPM = 900
        lateralG = 0
        tireGrip = 0
        nitro = 100
        driftScore = 0
        raceCheckpoint = 0
        raceCheckpointTotal = 0
        racePosition = selection == .cup ? 4 : 1
        heat = 0
        wantedLevel = 0
        damage = 0
        policeNearby = false
        input.clear()
        isPaused = false
        raceResult = nil
        resetToken += 1
        phase = .driving
        refreshRoute()
        feedback(.medium)
    }

    func finishSprint() {
        guard phase == .driving && raceResult == nil else { return }
        let won = sprintDistance >= sprintGoal
        completeEvent(won: won, distance: Int(sprintDistance), title: won ? "SPRINT COMPLETE" : "TIME'S UP",
                      reward: won ? 900 : max(0, Int(sprintDistance / 25)))
        bestSprintDistance = max(bestSprintDistance, Int(sprintDistance))
        store.set(bestSprintDistance, forKey: "bestSprintDistance")
    }

    func completeEvent(won: Bool, distance: Int, title: String, reward: Int) {
        guard phase == .driving && raceResult == nil else { return }
        let previousCash = cash
        earn(max(0, reward), reputation: won ? 140 : 35)
        let total = cash - previousCash
        if won {
            wins += 1
            Career.shared.win()
            if DriveMode.events.contains(mode), raceElapsed < (eventTimes[mode.rawValue] ?? .infinity) {
                eventTimes[mode.rawValue] = raceElapsed
                store.set(eventTimes, forKey: "streetEventTimes")
            }
            store.set(wins, forKey: "wins")
        }
        if won && (mode == .circuit || mode == .online) && (bestCircuitTime == 0 || raceElapsed < bestCircuitTime) {
            bestCircuitTime = raceElapsed
            store.set(bestCircuitTime, forKey: "bestCircuitTime")
        }
        isMapOpen = false
        raceResult = RaceResult(won: won, distance: distance, reward: total, title: title)
        if mode == .online && won { OnlineRacing.shared.sendFinish(checkpoint: raceCheckpointTotal) }
        input.clear()
        isPaused = true
        feedback(won ? .heavy : .light)
        if won { OnlineRacing.shared.submitScore(wins) }
    }

    func updateSprint(delta: TimeInterval, meters: Double) {
        guard phase == .driving && !isPaused && raceResult == nil else { return }
        raceElapsed += delta
        if mode == .freeRide {
            freeRideMeters += max(0, meters)
            if freeRideMeters >= 500 {
                freeRideMeters -= 500
                earn(100, reputation: 50)
            }
            return
        }
        sprintTime = max(0, sprintTime - delta)
        if mode == .lab || mode == .cup { return }
        if mode == .series {
            if currentLevel.goal == .distance { sprintDistance += max(0, meters) }
            let score = levelScore
            let won = score >= currentLevel.target
            if won || sprintTime <= 0 {
                let key = String(currentLevel.id)
                if won && raceElapsed < (bestTimes[key] ?? .infinity) {
                    bestTimes[key] = raceElapsed
                    store.set(bestTimes, forKey: "streetLevelTimes")
                }
                completeEvent(won: won, distance: score,
                              title: won ? "LEVEL \(currentLevel.id) CLEAR" : "TIME’S UP",
                              reward: won ? currentLevel.reward : 0)
            }
            return
        }
        if mode == .driftRush && (rushScore >= 500 || sprintTime <= 0) {
            let win = rushScore >= 500
            completeEvent(won: win, distance: rushScore, title: win ? "DRIFT MASTER" : "TIME’S UP",
                          reward: win ? mode.eventDetails.reward : 0)
            return
        }
        if (mode == .tour || mode == .speedTraps) && sprintTime <= 0 {
            completeEvent(won: false, distance: sitesPassed, title: "TIME’S UP", reward: 0)
            return
        }
        if mode == .sprint {
            sprintDistance += max(0, meters)
            if sprintDistance >= sprintGoal || sprintTime <= 0 { finishSprint() }
        }
        if (mode == .circuit || mode == .online) && sprintTime <= 0 {
            completeEvent(won: false, distance: raceCheckpoint, title: "RACE TIMEOUT", reward: 100)
        }
        if mode == .pursuit && sprintTime <= 0 {
            completeEvent(won: heat < 60, distance: Int(heat), title: heat < 60 ? "ESCAPED!" : "BUSTED", reward: heat < 60 ? 1100 : 80)
        }
    }

    func earn(_ amount: Int, reputation gainedRep: Int = 0) {
        guard amount > 0 || gainedRep > 0 else { return }
        reputation += gainedRep
        let next = max(level, 1 + reputation / Self.repPerRank)
        let payout = amount + (next - level) * 500
        cash += payout
        cashEarned += payout
        level = next
        store.set(cash, forKey: "cash")
        store.set(reputation, forKey: "reputation")
        store.set(level, forKey: "level")
    }

    func addDrift(points: Int) {
        guard points > 0 && phase == .driving && !isPaused else { return }
        Career.shared.drift(points)
        if mode == .driftRush {
            slideCount = raceElapsed - lastSlide <= 2 ? slideCount + 1 : 1
            multiplier = min(5, 1 + (slideCount - 1) / 4)
            rushScore += points * multiplier
            lastSlide = raceElapsed
        }
        driftScore += points
        earn(max(1, points / 3), reputation: max(1, points / 7))
    }

    func setPaint(_ selection: CarPaint) {
        paint = selection
        store.set(selection.rawValue, forKey: "paint.\(carStyle.rawValue)")
        feedback(.light)
    }

    @discardableResult
    func selectOrBuyCar(_ style: CarStyle) -> Bool {
        if !ownedCarStyles.contains(style.rawValue) {
            guard cash >= style.price else { return false }
            cash -= style.price
            store.set(cash, forKey: "cash")
            ownedCarStyles.insert(style.rawValue)
            store.set(Array(ownedCarStyles), forKey: "ownedCars")
        }
        carStyle = style
        let saved = store.string(forKey: "paint.\(style.rawValue)") ?? store.string(forKey: "paint")
        paint = CarPaint(rawValue: saved ?? "") ?? .electricBlue
        store.set(style.rawValue, forKey: "carStyle")
        feedback(.medium)
        resetToken += 1
        return true
    }

    func enginePrice() -> Int { 650 * (engineLevel + 1) }
    func handlingPrice() -> Int { 500 * (handlingLevel + 1) }
    func brakePrice() -> Int { 420 * (brakeLevel + 1) }
    func nitroPrice() -> Int { 575 * (nitroLevel + 1) }

    @discardableResult
    func buyEngine() -> Bool { purchase("engineLevel", price: enginePrice()) }
    @discardableResult
    func buyHandling() -> Bool { purchase("handlingLevel", price: handlingPrice()) }
    @discardableResult
    func buyBrakes() -> Bool { purchase("brakeLevel", price: brakePrice()) }
    @discardableResult
    func buyNitro() -> Bool { purchase("nitroLevel", price: nitroPrice()) }

    private func purchase(_ key: String, price: Int) -> Bool {
        let value: Int
        switch key {
        case "engineLevel": value = engineLevel
        case "handlingLevel": value = handlingLevel
        case "brakeLevel": value = brakeLevel
        default: value = nitroLevel
        }
        guard cash >= price && value < 5 else { return false }
        cash -= price
        let upgraded = value + 1
        switch key {
        case "engineLevel": engineLevel = upgraded
        case "handlingLevel": handlingLevel = upgraded
        case "brakeLevel": brakeLevel = upgraded
        default: nitroLevel = upgraded
        }
        store.set(cash, forKey: "cash")
        store.set(upgraded, forKey: key)
        feedback(.medium)
        return true
    }

    func setMapOpen(_ open: Bool) {
        guard !open || (phase == .driving && !isPaused && raceResult == nil) else { return }
        isMapOpen = open
    }

    private func resetMap() {
        isMapOpen = false
        playerX = 0
        playerZ = 35
        playerHeading = 0
        district = CityDistrict.at(x: playerX, z: playerZ).rawValue
    }

    func togglePause() {
        guard phase == .driving && raceResult == nil else { return }
        isMapOpen = false
        dispatchOpen = false
        photoMode = false
        isPaused.toggle(); input.clear()
    }

    func goToMenu() {
        clearSkills()
        Career.shared.flush()
        cupRace = nil
        startLights = 0
        courseRace = nil
        dispatchOpen = false
        delivery = nil
        photoMode = false
        route = nil
        pin = nil
        isMapOpen = false
        input.clear()
        isPaused = false
        raceResult = nil
        phase = .menu
        if mode == .online { OnlineRacing.shared.disconnect() }
    }

    func resetCar() {
        clearSkills()
        // A teleport could bypass a long leg. Reset the clock and gates together.
        if (mode == .lab || mode == .cup) && phase == .driving {
            start(mode)
            return
        }
        if delivery?.pickup == false { cancelDelivery() }
        resetMap()
        refreshRoute()
        lastSlide = -10
        multiplier = 1
        resetToken += 1; input.clear(); speedKPH = 0; gear = 1
        feedback(.light)
    }
    func cycleCamera() { cameraMode = (cameraMode + 1) % 3; feedback(.light) }
    func setHaptics(_ value: Bool) { hapticsEnabled = value; store.set(value, forKey: "haptics") }
    func setSound(_ value: Bool) { soundEnabled = value; store.set(value, forKey: "soundEnabled") }
    func setMusic(_ value: Bool) { musicEnabled = value; store.set(value, forKey: "musicEnabled") }
    func setAssist(_ value: Bool) { handlingAssist = value; store.set(value, forKey: "handlingAssist") }
    func setEasyDrive(_ value: Bool) { easyDrive = value; input.clear(); store.set(value, forKey: "easyDrive") }
    func setQuality(_ value: GraphicsQuality) { graphicsQuality = value; store.set(value.rawValue, forKey: "graphicsQuality") }
    func setHighFrameRate(_ enabled: Bool) {
        highFrameRateEnabled = enabled
        store.set(enabled, forKey: "highFrameRateEnabled")
    }
    func setRefraction(_ enabled: Bool) { screenRefractionEnabled = enabled; store.set(enabled, forKey: "screenRefractionEnabled") }
    func setWeather(_ value: StreetWeatherMode) { weather = value; store.set(value.rawValue, forKey: "streetWeather") }
    func setTimeOfDay(_ value: StreetTimeOfDay) { timeOfDay = value; store.set(value.rawValue, forKey: "streetTimeOfDay") }

    func feedback(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard hapticsEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
