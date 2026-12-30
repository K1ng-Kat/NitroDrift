import Foundation

/// Horizontal and vertical streets meet at 150 m intervals. Connect each end
/// to its two nearest junctions, then compare the possible one-bend paths
/// between junctions. Never draw a shortcut through a city block.
struct StreetPoint: Equatable {
    let x: Double
    let z: Double
    init(_ x: Double, _ z: Double) {
        self.x = x
        self.z = z
    }
    init(_ site: CitySite) { self.init(site.x, site.z) }
    func distance(_ other: Self) -> Double { abs(x - other.x) + abs(z - other.z) }
    private static func lane(_ a: Double) -> Double {
        min(450, max(-450, (a / 150).rounded() * 150))
    }
    private var vertical: Bool { x == Self.lane(x) }
    private var horizontal: Bool { z == Self.lane(z) }

    var snapped: Self {
        let a = Self.lane(x)
        let b = Self.lane(z)
        if abs(x - a) <= 11 && abs(z - b) <= 11 { return Self(a, b) }
        let limit: (Double) -> Double = { min(496, max(-496, $0)) }
        return abs(x - a) < abs(z - b) ? Self(a, limit(z)) : Self(limit(x), b)
    }

    private var ends: [Self] {
        if vertical && horizontal { return [self] }
        let v = vertical ? z : x
        return [floor(v / 150) * 150, ceil(v / 150) * 150].compactMap { lane in
            guard abs(lane) <= 450 else { return nil }
            return vertical ? Self(x, lane) : Self(lane, z)
        }
    }

    func path(to target: Self, heading: Double) -> [Self] {
        let s = snapped
        let t = target.snapped
        if s == t { return [s] }
        if (s.vertical && s.x == t.x) || (s.horizontal && s.z == t.z) { return [s, t] }
        var best = [Self]()
        var cost = Double.infinity
        for a in s.ends {
            for b in t.ends {
                for corner in [Self(a.x, b.z), Self(b.x, a.z)] {
                    var line = [s]
                    var length = 0.0
                    for point in [a, corner, b, t] {
                        guard let last = line.last, last != point else { continue }
                        length += last.distance(point)
                        if line.count >= 2 {
                            let prev = line[line.count - 2]
                            if (last.x - prev.x) * (point.x - last.x) + (last.z - prev.z) * (point.z - last.z) > 0 {
                                line.removeLast()
                            }
                        }
                        line.append(point)
                    }
                    guard line.count > 1 else { continue }
                    let bearing = atan2(line[1].x - s.x, s.z - line[1].z)
                    let rank = length + 7 * Double(line.count) + 30 * (1 - cos(bearing - heading))
                    if rank < cost {
                        best = line
                        cost = rank
                    }
                }
            }
        }
        return best
    }
}

struct StreetRoute {
    let points: [StreetPoint]
    let name: String
    let meters: Int
    let symbol: String
    let next: Int

    init(from car: StreetPoint, to target: StreetPoint, name: String, heading: Double) {
        let line = car.path(to: target, heading: heading)
        self.name = name
        points = line
        meters = Int(zip(line, line.dropFirst()).reduce(0.0) { $0 + $1.0.distance($1.1) }.rounded())
        guard line.count >= 2 else {
            symbol = "flag.checkered"
            next = 0
            return
        }
        let first = atan2(line[1].x - line[0].x, line[0].z - line[1].z)
        let angle = atan2(sin(first - heading), cos(first - heading))
        if abs(angle) > 0.90 {
            symbol = abs(angle) > 2.4 ? "arrow.uturn.down" : angle > 0 ? "arrow.turn.up.right" : "arrow.turn.up.left"
            next = 0
        } else if line.count > 2 {
            let second = atan2(line[2].x - line[1].x, line[1].z - line[2].z)
            symbol = sin(second - first) > 0 ? "arrow.turn.up.right" : "arrow.turn.up.left"
            next = Int(line[0].distance(line[1]).rounded())
        } else {
            symbol = "flag.checkered"
            next = meters
        }
    }
}
