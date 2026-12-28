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
