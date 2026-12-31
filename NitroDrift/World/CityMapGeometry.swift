import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum CityDistrict: String, CaseIterable {
    case westEnd = "WEST END"
    case midtown = "MIDTOWN"
    case downtown = "DOWNTOWN"
    case skylineEast = "SKYLINE EAST"
    case port = "PORT DISTRICT"

    static func at(x: Double, z: Double) -> Self {
        if x >= 140 { return z < 0 ? .skylineEast : .port }
        if x < -140 { return .westEnd }
        return z < -140 ? .midtown : .downtown
    }
}

/// North is -Z in the driving world. Use the same projection for both map sizes.
struct CityMapGeometry {
    static let roads = Array(stride(from: -450.0, through: 450.0, by: 150))
    static let extent = 520.0
    let scale: Double
    private let origin: CGPoint

    init(size: CGSize, focus: CGPoint? = nil) {
        let side = min(size.width, size.height)
        let ratio: Double = focus == nil ? max(1, side - 28) / (Self.extent * 2) : 0.19
        let center = focus ?? CGPoint(x: 0, y: 0)
        scale = ratio
        origin = CGPoint(x: size.width / 2 - center.x * ratio,
                         y: size.height / 2 - center.y * ratio)
    }

    func point(_ x: Double, _ z: Double) -> CGPoint {
        CGPoint(x: origin.x + x * scale, y: origin.y + z * scale)
    }

    /// Keep a tight pack legible around the player arrow and other dots.
    /// Only move a pin when it overlaps something. The map draws a leader
    /// back to the projected location for every displaced marker.
    static func rivalPin(_ actual: CGPoint, car: CGPoint, clearance: Double, dot: Double,
                         size: CGSize, occupied: [CGPoint]) -> CGPoint {
        let diameter = 2 * dot + 1.5
        func fits(_ p: CGPoint) -> Bool {
            p.x >= dot && p.x <= size.width - dot && p.y >= dot && p.y <= size.height - dot &&
                hypot(p.x - car.x, p.y - car.y) >= clearance - 0.1 &&
                !occupied.contains { hypot(p.x - $0.x, p.y - $0.y) < diameter }
        }
        guard !fits(actual), actual.x >= 0, actual.x <= size.width, actual.y >= 0, actual.y <= size.height else {
            return actual
        }
        let angle = atan2(Double(actual.y - car.y), Double(actual.x - car.x))
        let near = hypot(actual.x - car.x, actual.y - car.y) < clearance
        let origin = near ? car : actual
        let distance = near ? clearance : diameter
        for i in [0, -1, 1, -2, 2, -3, 3, -4, 4, -5, 5, 6] {
            let a = angle + Double(i) * .pi / 6
            let p = CGPoint(x: Double(origin.x) + cos(a) * distance, y: Double(origin.y) + sin(a) * distance)
            if fits(p) { return p }
        }
        return actual
    }

    // Rotate about the car, then place it on the map. Rotating the translated
    // path instead makes the marker orbit the corner of the canvas.
    func arrow(at center: CGPoint, heading: Double, radius: Double) -> [CGPoint] {
        let dx = sin(heading), dy = -cos(heading)
        func vertex(_ forward: Double, _ right: Double) -> CGPoint {
            CGPoint(x: center.x + radius * (dx * forward - dy * right),
                    y: center.y + radius * (dy * forward + dx * right))
        }
        return [vertex(1, 0), vertex(-0.75, -0.63), vertex(-0.75, 0.63)]
    }
}
