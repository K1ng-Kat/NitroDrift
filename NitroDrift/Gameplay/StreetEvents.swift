import Foundation

extension DriveMode {
    static let events: [Self] = [.tour, .speedTraps, .driftRush, .sprint, .circuit, .pursuit]
    var course: [CitySite] {
        switch self {
        case .tour: return [.arcade, .prism, .skybridge, .docks, .clockworks]
        case .speedTraps: return [.arcade, .prism, .skybridge]
        default: return []
        }
    }

    var eventDetails: (time: Int, reward: Int, icon: String, instructions: String) {
        switch self {
        case .tour: return (165, 2000, "map.fill", "Follow the route through all five landmarks.")
        case .speedTraps: return (120, 1500, "speedometer", "Pass each of three landmarks at 80 km/h or faster.")
        case .driftRush: return (60, 1250, "steeringwheel", "Chain slides within 2 s to reach 500 points. Up to 5×.")
        case .sprint: return (90, 900, "bolt.fill", "Cover 1,600 m before the clock runs out.")
        case .circuit: return (180, 1800, "flag.checkered", "Beat your rival through nine gates in order.")
        case .pursuit: return (75, 1100, "light.beacon.max.fill", "Survive the chase and finish below 60% heat.")
        case .online: return (180, 0, "network", "")
        default: return (90, 0, "car.fill", "")
        }
    }
}

extension GameSession {
    var currentSite: CitySite? {
        let sites = mode.course
        return sites.indices.contains(sitesPassed) ? sites[sitesPassed] : nil
    }

    var destination: StreetPoint? {
        if let run = courseRace { return run.next }
        if let site = currentSite { return StreetPoint(site) }
        if mode == .freeRide { return delivery?.stop.point ?? pin }
        if mode == .circuit || mode == .online, StreetSystems.checkpoints.indices.contains(raceCheckpoint) {
            let p = StreetSystems.checkpoints[raceCheckpoint]
            return StreetPoint(p.0, p.1)
        }
        return nil
    }

    var destinationName: String {
        if let run = courseRace { return run.nextLabel }
        if let site = currentSite { return site.name }
        if mode == .freeRide { return delivery?.stop.name ?? pinName }
        return "Gate \(raceCheckpoint+1)"
    }

    func navigate(to point: StreetPoint?, name: String = "Waypoint") {
        guard mode == .freeRide, delivery == nil else { return }
        pin = point?.snapped
        pinName = name
        refreshRoute()
        feedback(.light)
    }

    func refreshRoute() {
        guard let target = destination else {
            if route != nil { route = nil }
            return
        }
        route = StreetRoute(
            from: StreetPoint(playerX, playerZ), to: target, name: destinationName, heading: playerHeading)
    }

    func notice(_ text: String, deliveryUpdate: Bool = false) {
        deliveryNotice = deliveryUpdate
        toast = text
        hideNoticeAt = raceElapsed + (deliveryUpdate ? 3.6 : 2.35)
    }

    func observeStreets(x: Double, z: Double, speed: Double) {
        guard !isPaused else { return }
        if toast != nil && raceElapsed >= hideNoticeAt { toast = nil }
        if mode == .driftRush && multiplier != 1 && raceElapsed - lastSlide > 2 { multiplier = 1 }
        if mode == .lab || mode == .cup {
            observeCourse(x: x, z: z)
            return
        }
        guard mode == .freeRide || mode == .tour || mode == .speedTraps else { return }
        let delivering = delivery != nil
        if delivering { checkDelivery(x: x, z: z) }
        // Trigger across the whole road at any frame rate, including at high speed.
        if mode == .freeRide, !delivering, let target = pin, hypot(target.x - x, target.z - z) < 16 {
            pin = nil
            route = nil
            notice("Arrived  /  " + pinName)
            feedback(.light)
        }
        if mode == .freeRide && discovered.count == CitySite.allCases.count { return }
        guard let site = CitySite.allCases.first(where: { abs(z - $0.z) < 11 && abs(x - $0.x) < 13 }) else { return }
        if mode == .freeRide {
            guard !discovered.contains(site.id) else { return }
            discovered.insert(site.id)
            UserDefaults.standard.set(Array(discovered), forKey: "visitedCitySites")
            let prize = discovered.count == CitySite.allCases.count ? 1000 : 250
            earn(prize, reputation: 60)
            // A landmark and a parcel can share an arch. Acknowledge both
            // with one banner and one sound, even a few frames apart.
            if deliveryNotice, let toast {
                notice(toast + "  •  +\(prize) CR discovery", deliveryUpdate: true)
                return
            }
            notice("\(site.name)   +\(prize) CR")
        } else {
            guard site == currentSite else { return }
            if mode == .speedTraps && speed * 3.6 < 80 {
                if toast == nil { notice("Too slow  /  Pass at 80 km/h") }
                return
            }
            sitesPassed += 1
            if sitesPassed == mode.course.count {
                completeEvent(
                    won: true, distance: sitesPassed, title: mode == .tour ? "TOUR COMPLETE" : "TRAPS CLEARED",
                    reward: mode.eventDetails.reward)
                return
            }
            refreshRoute()
            notice(mode == .tour ? site.name + "  ✓" : "\(Int(speed * 3.6)) KM/H  ✓")
        }
        feedback(.medium)
        if soundEnabled { AudioDirector.shared.play(.checkpoint) }
    }

    func eventSummary(_ result: RaceResult) -> String {
        switch mode {
        case .lab, .cup: return courseRace?.progress ?? ""
        case .series: return currentLevel.score(result.distance)
        case .driftRush: return "\(result.distance) PTS"
        case .tour, .speedTraps: return "\(result.distance)/\(mode.course.count) SITES"
        case .pursuit: return "\(result.distance)% HEAT"
        case .sprint: return "\(result.distance) M"
        default: return "\(result.distance)/\(raceCheckpointTotal) GATES"
        }
    }
}
