import Foundation

/// A job lives inside Free Ride. The drive to the pickup is untimed and the
/// player keeps the car, speed, traffic, and original waypoint on completion.
struct DeliveryJob: Identifiable {
    enum Service: String, CaseIterable {
        case express = "Express"
        case fragile = "Fragile"
        case relay = "Relay"
        var icon: String {
            switch self {
            case .express: return "bolt.fill"
            case .fragile: return "shippingbox.fill"
            case .relay: return "point.topleft.down.to.point.bottomright.curvepath.fill"
            }
        }
    }
    struct Stop {
        let name: String
        let point: StreetPoint
        init(_ name: String, _ x: Double, _ z: Double) {
            self.name = name
            self.point = StreetPoint(x, z)
        }
        init(_ site: CitySite) {
            name = site.name
            point = StreetPoint(site)
        }
    }

    let id: String
    let name: String
    let service: Service
    let stops: [Stop]
    let seconds: Int
    let pay: Int

    private init(_ id: String, _ name: String, _ service: Service, _ stops: [Stop], _ seconds: Int, _ pay: Int) {
        self.id = id
        self.name = name
        self.service = service
        self.stops = stops
        self.seconds = seconds
        self.pay = pay
    }

    static let all = [
        DeliveryJob("rush", "High Score", .express, [Stop(.arcade), Stop(.prism)], 16, 350),
        DeliveryJob(
            "print", "Morning Edition", .express, [Stop("Press Hall", -75, 0), Stop("West End", -300, -225)], 36, 650),
        DeliveryJob(
            "rail", "Last Train", .express, [Stop("Terminal", 150, 75), Stop("North Station", -225, -300)], 49, 900),
        DeliveryJob("glass", "Crystal Clear", .fragile, [Stop(.prism), Stop(.skybridge)], 40, 700),
        DeliveryJob("vinyl", "Rare Pressing", .fragile, [Stop("Record Shop", 75, 150), Stop(.clockworks)], 48, 850),
        DeliveryJob("lens", "Long Exposure", .fragile, [Stop(.docks), Stop("Studios", -225, -150)], 72, 1150),
        DeliveryJob(
            "repair", "Pit Crew", .relay, [Stop(.arcade), Stop("Machine Shop", -150, -75), Stop(.clockworks)], 65,
            1000),
        DeliveryJob(
            "sound", "Sound Check", .relay,
            [Stop(.skybridge), Stop(.docks), Stop("Club 45", -75, 300), Stop(.clockworks)], 92, 1500),
        DeliveryJob(
            "loop", "Night Shift", .relay,
            [Stop(.clockworks), Stop(.prism), Stop(.skybridge), Stop(.docks), Stop("South Pier", 0, 375)], 156, 2250),
    ]

    var fastTime: Int { seconds * 2 / 3 }
    var bonus: Int { pay / 2 }
    var bonusRule: String {
        switch service {
        case .express: return "Finish in \(fastTime) s"
        case .fragile: return "Avoid traffic and wall hits"
        case .relay: return "Finish all stops in \(fastTime) s"
        }
    }

    // Only evaluate paths for the board, never during a normal driving frame.
    var path: [StreetPoint] {
        var result = [stops[0].point]
        for stop in stops.dropFirst() {
            let leg = result.last!.path(to: stop.point, heading: 0)
            result.append(contentsOf: leg.dropFirst())
        }
        return result
    }

    var meters: Int {
        let p = path
        return Int(zip(p, p.dropFirst()).reduce(0.0) { $0 + $1.0.distance($1.1) })
    }
}

struct DeliveryRecord: Codable {
    var best: Double
    var deliveries: Int
    var bonusEarned: Bool
}

struct DeliveryRun {
    let job: DeliveryJob
    var index = 0
    var began = 0.0
    var clean = true
    var pickup: Bool { index == 0 }
    var stop: DeliveryJob.Stop { job.stops[index] }
    func secondsLeft(_ now: Double) -> Int {
        max(0, job.seconds - (pickup ? 0 : Int(now - began)))
    }
}
