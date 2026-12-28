import Foundation

/// One draw record per piece. Keep the four float4s in sync with City.metal.
struct CityPart {
    enum Surface: Int {
        case steel, brick, concrete, glass, tower, shop, canvas, sign, lamp, signal, ac, tank
        case cementTrim, enamel, polymer
    }
    let center: SIMD4<Float> // xyz in block space, surface
    let size: SIMD4<Float>   // width, height, depth, rotation about Y
    let tint: SIMD4<Float>   // sRGB, surface parameter
    let slope: SIMD4<Float>  // local rise per metre along X and Z
}

/// Streets are 150 m apart. Work in a storefront's coordinates, +Z towards
/// the street, and rotate the same kit around the four faces of a block.
final class CityArchitecture {
    static let signs = ["NITRO", "MIDTOWN", "RACING", "CAFE", "ARCADE", "MOTORS",
                        "MARKET", "DINER", "LUMEN", "STUDIO", "NOODLES", "VINYL",
                        "GARAGE", "HOTEL", "RAMEN", "METRO"]
    private static let accents = [0xba4331, 0x166568, 0xe39235, 0x244376, 0x883451, 0x247986]
    private static let walls = [
        [0xa55e49, 0xba785c, 0x80493e, 0x905647],
        [0xd1b698, 0xa39889, 0xcfc4ac, 0x8e9799],
        [0x446074, 0x45616a, 0x677884, 0x384854]
    ]
    private let steel = 0x303945
    private let trim = 0xd2c9b6
    private var seed: UInt64
    private var side = 0
    private(set) var boxes: [CityPart] = []
    private(set) var details: [CityPart] = []
    private(set) var cylinders: [CityPart] = []

    init(x: Int, z: Int, buildings: Bool = true) {
        // Each block owns its stream. Culling and generation order cannot
        // affect the architecture of a neighbouring block.
        seed = 0xda71f7 &+ UInt64((x + 375) * 751 + z + 375)
        for edge in 0..<4 {
            side = edge
            if buildings {
                // Continue the existing sidewalk up to the shop thresholds.
                part(-2.45, 0.06, 58.3, 116.6, 0.2, 4.9, 0x454953, .cementTrim)
                row()
            }
            street()
            // One owner per span, with a matching pole on the opposite side.
            if edge < 2 && (edge == 0 ? z : x) < 375 { cables() }
        }
        side = 0
        if buildings {
            for u: Float in [-18, 18] {
                for v: Float in [-18, 18] { tower(u, v) }
            }
        }
    }

    /// Close the view past each of the 28 dead ends. Keep the street and
    /// the existing automatic turnaround at 497 m completely unobstructed.
    init(perimeter edge: Int, road: Int) {
        seed = 0xafe732 &+ UInt64(edge * 1000 + road + 450)
        side = edge
        // These parts are local to the end of the road, 500 m from downtown.
        for sign: Float in [-1, 1] {
            tower(sign * Float(37 + pick(12)), Float(42 + pick(24)))
            // At each outer corner only one street owns the shared lot.
            let outward = edge == 1 ? -sign : sign
            if edge % 2 == 1 && Float(road) * outward == 450 { continue }
            let h = Float(3 + pick(6)) * 3.2
            let style = pick(3)
            let wall: CityPart.Surface = [.brick, .concrete, .glass][style]
            let x = sign * 45
            part(x, 0.1, -11, 61, 0.2, 51, 0x535967, .cementTrim)
            part(x, h / 2, -10, 52, h, 42, Self.walls[style][pick(4)], wall, pick(997))
            part(x, h, -10, 53, 0.6, 43, trim, .cementTrim)
            part(x, 3.2, -10, 53, 0.35, 43, steel)
        }
        tower(Float(pick(15) - 7), Float(26 + pick(10)))
        part(0, 0.46, 0.6, 27, 0.85, 0.76, 0x898d93, .cementTrim)
        part(0, 0.94, 0.6, 27, 0.22, 0.65, steel)
        for i in -5...5 {
            let x = Float(i) * 2.45
            part(x, 0.69, 0.2, 1.3, 0.25, 0.07, 0xffa72d, .enamel)
            if i.isMultiple(of: 2) {
                part(x, 1.13, 0.6, 0.38, 0.16, 0.3, 0xff5316, .lamp)
            }
        }
    }

    private func pick(_ count: Int) -> Int {
        seed = 2862933555777941757 &* seed &+ 3037000493
        return Int((seed >> 33) % UInt64(count))
    }

    private func part(_ x: Float, _ y: Float, _ z: Float,
                      _ w: Float, _ h: Float, _ d: Float, _ color: Int,
                      _ surface: CityPart.Surface = .steel, _ param: Int = 0,
                      riseX: Float = 0, riseZ: Float = 0, turn: Int = 0,
                      round: Bool = false, detail: Bool = false) {
        let position: SIMD2<Float>
        switch side {
        case 0: position = [x, z]
        case 1: position = [z, -x]
        case 2: position = [-x, -z]
        default: position = [-z, x]
        }
        let item = CityPart(
            center: [position.x, y, position.y, Float(surface.rawValue)],
            size: [w, h, d, Float(side + turn) * .pi / 2],
            tint: [Float(color >> 16) / 255, Float((color >> 8) & 255) / 255,
                   Float(color & 255) / 255, Float(param)],
            slope: [riseX, riseZ, 0, 0])
        if round { cylinders.append(item) }
        else if detail { details.append(item) }
        else { boxes.append(item) }
    }

    private func row() {
        // Pinwheel plan: the last 17 metres belong to the next corner lot.
        var left: Float = -56
        for lot in 0..<5 {
            let right: Float = lot == 4 ? 39 : -56 + Float(lot + 1) * 19 + Float(pick(5) - 2)
            let x = (left + right) / 2
            let w = right - left - 0.16
            left = right
            let floors = 2 + pick(6)
            let style = pick(3)
            let color = Self.walls[style][pick(4)]
            let ledge = style == 2 ? 0x8595a1 : trim
            let h = Float(floors) * 3.2
            let roof = 4.6 + h
            let surface: CityPart.Surface = [.brick, .concrete, .glass][style]
            part(x, 2.3, 47.5, w, 4.6, 17, steel)
            part(x, 4.6 + h / 2, 47.5, w, h, 17, color, surface, pick(997))
            part(x, roof, 47.5, w + 0.12, 0.5, 17.8, ledge, style == 2 ? .steel : .cementTrim)
            part(x, roof + 0.34, 47.5, w - 0.5, 0.24, 16.8, steel)
            part(x, 4.55, 56, w, 0.38, 1.22, ledge, style == 2 ? .steel : .cementTrim)
            for edge: Float in [-1, 1] {
                part(x + edge * (w / 2 - 0.29), roof / 2, 56, 0.55, roof, 0.54, ledge, style == 2 ? .steel : .cementTrim)
            }
            storefront(x, w)
            if lot == 0 {
                side = (side + 3) % 4
                storefront(47.5, 16.7)
                side = (side + 1) % 4
            }
            let featureX = x - w * 0.22
            for floor in 0..<floors {
                let y = 4.85 + Float(floor) * 3.2
                if style == 0 { fireEscape(featureX, y, floor, floors) }
                if style == 1 { balcony(featureX, y, w * 0.39) }
                if style == 2 {
                    part(x, y, 56.18, w, 0.18, 0.76, ledge, style == 2 ? .steel : .cementTrim)
                } else if pick(3) == 0 {
                    airConditioner(x + w * 0.29, y + 0.34)
                }
            }
            if pick(4) == 0 { tank(x, roof + 0.46) }
            else { part(x + 2, roof + 1.3, 47, 5.1, 1.8, 4.3, 0x616975) }
        }
    }

    private func storefront(_ x: Float, _ w: Float) {
        let accent = Self.accents[pick(Self.accents.count)]
        let name = pick(Self.signs.count)
        part(x, 1.96, 56.04, w - 1, 3.55, 0.24, 0x365060, .shop, name)
        part(x, 3.99, 56.25, w - 0.9, 0.93, 0.34, accent, .enamel)
        part(x, 4, 56.44, Float(Self.signs[name].count) * 0.69, 0.76, 0.07, accent, .sign, name)
        for dx: Float in [-0.95, 0.95] {
            part(x + dx, 1.52, 56.22, 0.12, 2.71, 0.17, steel, detail: true)
        }
        part(x, 2.86, 56.23, w - 1, 0.09, 0.12, steel, detail: true)
        for i in -2...2 {
            part(x + Float(i) * (w - 1) / 5, 1.83, 56.21, 0.14, 3.35, 0.21, steel, detail: true)
        }
        if pick(3) != 0 {
            part(x, 3.2, 57.15, w - 1.25, 0.13, 2, accent, .canvas, name, riseZ: -0.29)
            part(x, 2.8, 58.13, w - 1.25, 0.29, 0.11, accent, .canvas, name)
        } else {
            part(x, 3.42, 56.92, w - 1.1, 0.16, 1.6, steel)
            part(x, 3.34, 57.61, w - 1.4, 0.08, 0.13, 0xffd88e, .lamp)
        }
        // Projecting signs are readable along the direction of travel.
        if pick(3) == 0 {
            let post = x + w * 0.36
            part(post, 6.32, 57.68, 0.16, 0.18, 3.46, steel)
            part(post, 5.72, 58.03, 2.8, 1.11, 0.31, accent, .sign, name, turn: 1)
        }
    }

    private func balcony(_ x: Float, _ y: Float, _ w: Float) {
        part(x, y, 56.79, w, 0.22, 1.62, trim, .cementTrim)
        part(x, y + 0.55, 57.52, w, 0.88, 0.12, 0x465d6a)
        part(x, y + 1.04, 57.54, w, 0.11, 0.15, steel, detail: true)
        for end: Float in [-1, 1] {
            part(x + end * (w / 2 - 0.06), y + 0.54, 56.76, 0.12, 0.9, 1.59, steel, detail: true)
        }
    }

    private func fireEscape(_ x: Float, _ y: Float, _ floor: Int, _ count: Int) {
        part(x, y, 56.82, 5.4, 0.14, 1.68, steel)
        part(x, y + 1, 57.6, 5.4, 0.09, 0.09, steel)
        for i in -4...4 {
            part(x + Float(i) * 0.65, y + 0.5, 57.6, 0.06, 1, 0.06, steel, detail: true)
        }
        guard floor + 1 < count else { return }
        let direction: Float = floor.isMultiple(of: 2) ? 1 : -1
        part(x, y + 1.6, 56.94, 4, 0.19, 1, steel, riseX: direction * 0.8)
        part(x, y + 2.56, 57.43, 4, 0.09, 0.08, steel, riseX: direction * 0.8, detail: true)
    }

    private func airConditioner(_ x: Float, _ y: Float) {
        part(x, y, 56.33, 1.15, 0.67, 0.65, 0xc4c2b5, .ac, detail: true)
        part(x, y - 0.37, 56.38, 1.26, 0.11, 0.79, steel, detail: true)
    }

    private func tank(_ x: Float, _ y: Float) {
        for dx: Float in [-1.1, 1.1] {
            for dz: Float in [-1.1, 1.1] {
                part(x + dx, y + 0.99, 50 + dz, 0.22, 2, 0.22, steel)
            }
        }
        part(x, y + 3.97, 50, 4.3, 4, 4.3, 0x9e7150, .tank, round: true)
        part(x, y + 6.08, 50, 4.68, 0.26, 4.68, steel, round: true)
    }

    private func tower(_ x: Float, _ z: Float) {
        let w = Float(22 + pick(10))
        let h = Float(15 + pick(25)) * 3.4
        let variant = pick(4)
        let color = Self.walls[2][variant]
        part(x, h / 2, z, w, h, w, color, .tower, pick(997))
        if variant == 1 || variant == 2 {
            for i in -2...2 {
                let u = Float(i) * (w / 4 - 0.28)
                for sign: Float in [-1, 1] {
                    part(x + u, h / 2, z + sign * w / 2, 0.87, h, 0.96, 0xaab6b8)
                    part(x + sign * w / 2, h / 2, z + u, 0.96, h, 0.87, 0xaab6b8)
                }
            }
        } else if variant == 0 {
            for i in 1...3 {
                part(x, Float(i) * h / 4, z, w + 0.6, 1.24, w + 0.6, steel)
            }
        }
        let crown = Float(2 + pick(5)) * 3.4
        part(x, h + crown / 2, z, w * 0.72, crown, w * 0.72, color, .tower, pick(997))
        part(x, h, z, w + 0.6, 1, w + 0.6, steel)
        part(x, h + crown, z, w * 0.73, 0.62, w * 0.73, trim, .cementTrim)
        if pick(3) == 0 {
            part(x, h + crown + 4, z, 0.49, 8, 0.49, steel)
            part(x, h + crown + 8, z, 0.56, 0.7, 0.56, 0xff432d, .lamp)
        }
    }

    private func street() {
        for u: Float in [-36, 0, 36] {
            part(u, 4.12, 61.8, 0.2, 7.94, 0.2, steel, round: true)
            part(u, 0.71, 61.8, 0.39, 1.1, 0.39, steel, round: true)
            part(u, 8, 63.32, 0.15, 0.16, 3.2, steel, riseZ: 0.11)
            part(u, 8.12, 65, 0.62, 0.21, 1.33, steel)
            part(u, 8, 65, 0.56, 0.09, 1.24, 0xffdfab, .lamp)
            if u != 0 {
                part(u + 3, 0.72, 61.57, 0.86, 1.1, 0.82, 0x24605a, .polymer, detail: true)
                part(u + 3, 1.33, 61.57, 0.94, 0.15, 0.88, steel, detail: true)
                part(u + 3, 1.11, 62, 0.58, 0.17, 0.09, 0x10191c, detail: true)
            }
        }
        // One mast per corner. The lens index and axis select the same
        // green / amber / red state the traffic simulation observes.
        part(61.8, 3.63, 61.8, 0.28, 6.96, 0.28, steel, round: true)
        part(61.8, 6.28, 64, 0.11, 0.14, 4.45, steel, riseZ: 0.32, detail: true)
        part(61.8, 7, 66.35, 0.21, 0.22, 9.36, steel)
        for v: Float in [66, 70.3] {
            part(61.8, 6.06, v, 0.59, 1.76, 0.96, 0xe4a632, .enamel)
            part(61.49, 6.06, v, 0.07, 1.53, 0.83, steel, detail: true)
            part(62.09, 6.06, v, 0.13, 1.62, 0.83, 0x192029)
            for i in 0...2 {
                part(62.18, 6.56 - Float(i) * 0.5, v, 0.41, 0.41, 0.08,
                     [0xff3720, 0xffb416, 0x39ff9b][i], .signal, (side % 2) * 3 + i, turn: 1)
            }
        }
    }

    private func cables() {
        // Span both sides of a 24 m road. The end posts coincide with the
        // paired lamps; adjacent segments share the exact same endpoint.
        for u: Float in [-36, 36] {
            for z: Float in [61.8, 88.2] {
                part(u, 9, z, 0.13, 2.1, 0.13, steel, detail: true)
            }
            for j in 0..<2 {
                let sag: Float = j == 0 ? 1.12 : 1.86
                func height(_ t: Float) -> Float { 10 - sag * 4 * t * (1 - t) }
                for i in 0..<10 {
                    let a = height(Float(i) / 10)
                    let b = height(Float(i + 1) / 10)
                    part(u, (a + b) / 2, 61.8 + (Float(i) + 0.5) * 2.64,
                         0.042, 0.042, 2.64, 0x20232b, .polymer, riseZ: (b - a) / 2.64, detail: true)
                }
            }
        }
    }
}
