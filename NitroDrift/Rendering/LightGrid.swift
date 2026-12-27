import Foundation

/// Broad phase for the two renderers. A 4 m street tile contains up to
/// eight local luminaires. Compact records follow the index rows, so a
/// fragment needs just one texture for both the list and the light data.
struct LightGrid {
    typealias Texel = SIMD4<Float>
    static let width = 512
    static let side = 256
    static let recordRow = side
    static let perRow = width / 4
    private(set) var pixels = [Texel](repeating: .zero, count: width * side)
    private var scores = [SIMD8<Float>](repeating: .init(repeating: .infinity), count: side * side)
    private(set) var count = 0

    mutating func add(_ parts: [CityPart], block: SIMD2<Float>) {
        for part in parts {
            let surface = CityPart.Surface(rawValue: Int(part.center.w))
            guard surface == .sign || surface == .lamp || surface == .shop else { continue }
            let color = SIMD3(part.tint.x, part.tint.y, part.tint.z)
            let axis = SIMD2(cos(part.size.w), -sin(part.size.w))
            var center = block + SIMD2(part.center.x, part.center.z)
            let radiance: SIMD3<Float>
            let radius: Float, extent: Float, kind: Float
            switch surface {
            case .sign:
                kind = 1
                // Set the effective source just in front of the sign housing
                // to let its light reach the supporting wall and canopy.
                if part.size.z < 0.2 { center += SIMD2(-axis.y, axis.x) * 0.65 }
                radiance = color * color
                extent = part.size.x * 0.42
                radius = 11
            case .shop:
                kind = 2
                center += SIMD2(-axis.y, axis.x) * 0.35
                radiance = Int(part.tint.w) % 3 == 0 ? [0.48, 0.78, 1] : [1, 0.64, 0.33]
                radius = 7.5
                extent = part.size.x * 0.46
            default:
                guard part.center.y < 15 else { continue } // tower obstruction beacons
                let overhead = part.center.y > 6
                kind = overhead ? 3 : 4
                radiance = color * color
                radius = overhead ? 17.5 : 6.8
                extent = overhead ? 0 : part.size.x * 0.46
            }

            if count % Self.perRow == 0 {
                pixels.append(contentsOf: repeatElement(.zero, count: Self.width))
            }
            let start = Self.width * Self.recordRow + count * 4
            pixels[start] = [center.x, part.center.y, center.y, radius]
            pixels[start + 1] = [radiance.x, radiance.y, radiance.z, kind]
            pixels[start + 2] = [axis.x, axis.y, extent, 0]
            count += 1 // one-based ID, zero terminates a tile list

            let reach = radius + extent
            let lo = center - SIMD2<Float>(repeating: reach)
            let hi = center + SIMD2<Float>(repeating: reach)
            for z in Self.cell(lo.y)...Self.cell(hi.y) {
                for x in Self.cell(lo.x)...Self.cell(hi.x) {
                    let sample = SIMD2<Float>(Float(x * 4 - 510), Float(z * 4 - 510))
                    let delta = sample - center
                    let along = max(-extent, min(extent, delta.x * axis.x + delta.y * axis.y))
                    let d = delta - axis * along
                    let d2 = d.x * d.x + d.y * d.y
                    // Include even lights which only graze a corner of the tile.
                    guard d2 <= (radius + 2.83) * (radius + 2.83) else { continue }
                    let tile = z * Self.side + x
                    var score = d2, id = Float(count)
                    for i in 0..<8 where score < scores[tile][i] {
                        swap(&scores[tile][i], &score)
                        swap(&pixels[tile * 2 + i / 4][i % 4], &id)
                        if id == 0 { break }
                    }
                }
            }
        }
    }

    private static func cell(_ x: Float) -> Int {
        max(0, min(side - 1, Int(floor(x * 0.25)) + side / 2))
    }
}

/// A much smaller, independently refreshed list for moving pairs of lights.
/// A whole car is one record. Rank by distance to its beam, so even in a
/// traffic jam only the four nearest overlapping beams reach the shader.
struct VehicleLightGrid {
    typealias Texel = SIMD4<Float>
    static let width = 64, height = 67
    private(set) var pixels = [Texel](repeating: .zero, count: width * height)
    private var scores = [Texel](repeating: .zero, count: width * width)
    private var count = 0

    mutating func reset() {
        count = 0
        pixels.withUnsafeMutableBufferPointer { $0.update(repeating: .zero) }
        scores.withUnsafeMutableBufferPointer { $0.update(repeating: .init(repeating: .infinity)) }
    }

    mutating func add(position p: SIMD2<Float>, forward f: SIMD2<Float>,
                      head: Texel, tail: Texel) {
        guard count < Self.width else { return }
        pixels[4096 + count] = [p.x, p.y, f.x, f.y]
        pixels[4160 + count] = head
        pixels[4224 + count] = tail
        count += 1
        let end = p + f * head.w
        for z in Self.cell(min(p.y, end.y) - 12)...Self.cell(max(p.y, end.y) + 12) {
            for x in Self.cell(min(p.x, end.x) - 12)...Self.cell(max(p.x, end.x) + 12) {
                let d = SIMD2<Float>(Float(x * 16 - 504), Float(z * 16 - 504)) - p
                let along = max(-tail.z, min(head.w, d.x * f.x + d.y * f.y))
                let delta = d - f * along
                var score = delta.x * delta.x + delta.y * delta.y
                guard score < 24 * 24 else { continue }
                let i = z * Self.width + x
                var id = Float(count)
                for j in 0..<4 where score < scores[i][j] {
                    swap(&scores[i][j], &score)
                    swap(&pixels[i][j], &id)
                    if id == 0 { break }
                }
            }
        }
    }

    private static func cell(_ x: Float) -> Int {
        max(0, min(width - 1, Int(floor(x / 16)) + 32))
    }
}
