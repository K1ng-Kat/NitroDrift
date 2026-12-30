import Foundation

/// One draw record per piece. Keep the four float4s in sync with City.metal.
struct CityPart {
    enum Surface: Int {
        case steel, brick, concrete, glass, tower, shop, canvas, sign, lamp, signal, ac, tank
        case cementTrim, enamel, polymer, lightStrip, clock, paper, carriage, gondola
    }
    let center: SIMD4<Float> // xyz in block space, surface
    let size: SIMD4<Float>   // width, height, depth, rotation about Y
    let tint: SIMD4<Float>   // sRGB, surface parameter
    let slope: SIMD4<Float>  // local rise per metre along X and Z, motion, pivot
    enum Motion: Int { case fixed, wheel, cabin, train, lantern }
}

/// Streets are 150 m apart. Work in a storefront's coordinates, +Z towards
/// the street, and rotate the same kit around the four faces of a block.
final class CityArchitecture {
    private static let shops = [
        "NITRO", "MIDTOWN", "RACING", "CAFE", "ARCADE", "MOTORS", "MARKET", "DINER",
        "LUMEN", "STUDIO", "NOODLES", "VINYL", "GARAGE", "HOTEL", "RAMEN", "METRO",
        "ROAST", "PIER", "BAKERY", "CINEMA", "HIFI", "FOUNDRY", "FLUX", "BAY 04"
    ]
    static let signs = shops + CitySite.allCases.map { $0.name.uppercased() }

    /// Posters and vertical shop signs share the existing 512 px wide atlas.
    /// Plain type uses row indices. A negative sign parameter points at the
    /// first pixel row of a full-colour panel, including its reflected face.
    enum Panel: Int, CaseIterable {
        case apex, sunset, orbit, tach, rail, ocean
        case neon, hifi, hotel, club, turbo, diner, nova, quay

        var vertical: Bool { rawValue >= Panel.neon.rawValue }
        var row: Int {
            let count = Panel.neon.rawValue
            return CityArchitecture.signs.count * 64 + min(count, rawValue) * 192 + max(0, rawValue - count) * 128
        }
        var accent: Int {
            switch self {
            case .apex, .neon: return 0xff297f
            case .sunset, .club: return 0xbf59ff
            case .orbit, .hotel: return 0xffc054
            case .tach, .turbo, .diner: return 0xff572f
            case .rail, .nova, .hifi: return 0x18d1ff
            case .ocean, .quay: return 0xff931f
            }
        }
    }
    private struct Streetscape {
        let colors: [Int]
        let stores: [Int]
        let styles: [Int] // frequencies for brick, concrete and glass
        let baseFloors: Int
        let light: Int
    }
    private static let profiles: [CityDistrict: Streetscape] = [
        .downtown: Streetscape(colors: [0xe72373, 0x0fb3c9, 0x7c47dc, 0xc4405d],
                              stores: [0, 2, 4, 7, 9, 10, 11, 14, 20, 22], styles: [0, 1, 2, 0, 2],
                              baseFloors: 3, light: 0xffc3c4),
        .midtown: Streetscape(colors: [0xeb9e2a, 0x2f68b8, 0x804fc2, 0xdc6c32],
                              stores: [1, 3, 6, 8, 13, 15, 16, 18, 19], styles: [1, 1, 2, 0, 1],
                              baseFloors: 4, light: 0xffe3ac),
        .westEnd: Streetscape(colors: [0xd74626, 0xcd8e29, 0xb83835, 0x298875],
                             stores: [3, 5, 6, 7, 11, 12, 16, 18, 21], styles: [0, 0, 1, 0, 0],
                             baseFloors: 2, light: 0xffaf69),
        .skylineEast: Streetscape(colors: [0x157be0, 0x12cda0, 0x5d59d2, 0x1fbaca],
                                 stores: [2, 3, 8, 9, 13, 14, 15, 19, 20, 22], styles: [2, 2, 2, 1, 2],
                                 baseFloors: 6, light: 0x90dcff),
        .port: Streetscape(colors: [0xee681d, 0x15969c, 0xd99432, 0x1474a8],
                          stores: [0, 5, 6, 7, 10, 12, 17, 21, 23], styles: [1, 0, 1, 2, 1],
                          baseFloors: 2, light: 0xffc992)
    ]
    private static let walls = [
        [0xa55e49, 0xba785c, 0x80493e, 0x905647],
        [0xd1b698, 0xa39889, 0xcfc4ac, 0x8e9799],
        [0x446074, 0x45616a, 0x677884, 0x384854]
    ]
    private let steel = 0x303945
    private let trim = 0xd2c9b6
    private var seed: UInt64
    private var side = 0
    private var district: CityDistrict = .downtown
    private var profile: Streetscape { Self.profiles[district]! }
    private(set) var boxes: [CityPart] = []
    private(set) var details: [CityPart] = []
    private(set) var cylinders: [CityPart] = []

    init(x: Int, z: Int, buildings: Bool = true) {
        // Each block owns its stream. Culling and generation order cannot
        // affect the architecture of a neighbouring block.
        seed = 0xda71f7 &+ UInt64((x + 375) * 751 + z + 375)
        for edge in 0..<4 {
            side = edge
            // Style both sides of a street for the district the driver sees
            // on the HUD, even along the border between two neighbourhoods.
            let dx = [0, 75, 0, -75][edge], dz = [75, 0, -75, 0][edge]
            district = CityDistrict.at(x: Double(x + dx), z: Double(z + dz))
            if buildings {
                // Continue the existing sidewalk up to the shop thresholds.
                part(-2.45, 0.06, 58.3, 116.6, 0.2, 4.9, 0x454953, .cementTrim)
                // Vary opposing corners independently without consuming any
                // of the seeded building or storefront choices.
                row(variation: (x + 375) / 150 * 2 + (z + 375) / 150 * 3 + edge)
            }
            street()
            // One owner per span, with a matching pole on the opposite side.
            if edge < 2 && (edge == 0 ? z : x) < 375 {
                // Festival lights line the cross streets but leave the north
                // and south approaches to the station clock unobscured.
                let festival = district == .westEnd && (edge == 0 || (x == -375 && z == -75))
                cables(lanterns: festival)
            }
            if edge == 1 && buildings {
                // These spans cross north/south avenues in block coordinates.
                side = 0
                if z == -225 && (x == 75 || x == 225) {
                    elevatedLine(street: Float(x + 75))
                }
                if z == 75 && (x == 75 || x == 225) {
                    dockCrane()
                }
                side = edge
            }
        }
        side = 0
        if buildings {
            district = CityDistrict.at(x: Double(x), z: Double(z))
            for u: Float in [-18, 18] {
                for v: Float in [-18, 18] { tower(u, v) }
            }
        }
    }

    init(site: CitySite) {
        seed = 0x5eed &+ UInt64(site.rawValue)
        switch site {
        case .arcade: arcade(); observationWheel()
        case .prism: prism()
        case .clockworks: clockworks()
        case .skybridge: skybridge()
        case .docks: docks()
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
                      round: Bool = false, detail: Bool = false,
                      motion: CityPart.Motion = .fixed, pivot: Float = 0) {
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
            slope: [riseX, riseZ, Float(motion.rawValue), pivot])
        if round { cylinders.append(item) }
        else if detail { details.append(item) }
        else { boxes.append(item) }
    }

    private func row(variation: Int) {
        // Pinwheel plan: the last 17 metres belong to the next corner lot.
        var left: Float = -56
        let styleBook = profile
        for lot in 0..<5 {
            let right: Float = lot == 4 ? 39 : -56 + Float(lot + 1) * 19 + Float(pick(5) - 2)
            let x = (left + right) / 2
            let w = right - left - 0.16
            left = right
            let floors = styleBook.baseFloors + pick(district == .port ? 3 : 5)
            let style = styleBook.styles[pick(styleBook.styles.count)]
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
            let blade = lot == 4 || (lot == 1 && (district == .downtown || district == .skylineEast))
            if blade {
                bladeSign(x + w * 0.39, variation: variation + (lot == 4 ? 1 : 0))
            }
            switch district {
            case .downtown where lot == 0 || lot == 3:
                let tint = styleBook.colors[(variation + lot) % styleBook.colors.count]
                part(x, roof - 0.48, 56.19, w, 0.22, 0.56, tint, .lightStrip)
                part(x + w / 2 - 0.29, roof / 2 + 2.1, 56.33, 0.18, roof - 4.98, 0.19, tint, .lightStrip)
            case .midtown:
                part(x, roof + 0.9, 55.4, w * 0.72, 1.15, 1.5, trim, .cementTrim)
                part(x, roof + 1.95, 55.3, w * 0.46, 1, 1.5, ledge, .cementTrim)
                part(x, roof + 0.95, 56.2, w * 0.64, 0.14, 0.14, 0xf4ae56, .lightStrip)
                if lot == 3 {
                    // Stepped, gold-tipped fins frame the hotel cornices.
                    for i in -2...2 {
                        let u = x + Float(i) * 1.23
                        let height = 8 - Float(abs(i)) * 1.47
                        let y = roof + height / 2 - 2
                        part(u, y, 56.58, 1.08, height, 1.32, 0x826c52)
                        part(u, y, 57.29, 0.22, height, 0.16, 0xffae39, .lightStrip)
                        part(u, y + height / 2, 56.57, 1.15, 0.21, 1.61, 0xffdc8f, .lightStrip)
                    }
                }
            case .skylineEast:
                part(x - w / 2 + 0.29, 4.6 + h / 2, 56.35, 0.18, h, 0.24,
                     lot.isMultiple(of: 2) ? 0x28b6e9 : 0x4279b6, .lightStrip)
            case .westEnd:
                part(x, roof - 0.47, 56.1, w, 0.32, 0.91, 0x835647, .cementTrim)
            case .port:
                for s: Float in [-1, 1] {
                    part(x + s * w * 0.25, 4.6 + h / 2, 56.3, 0.38, h, 0.79, 0xb66129, .enamel)
                }
            default: break
            }
            storefront(x, w, fin: blade)
            if lot == 0 {
                side = (side + 3) % 4
                storefront(47.5, 16.7, fin: true)
                cornerBoard(variation: variation + (side == 1 ? 3 : 0), roof: roof)
                side = (side + 1) % 4
            }
            let featureX = x - w * 0.22
            for floor in 0..<floors {
                let y = 4.85 + Float(floor) * 3.2
                if style == 0 { fireEscape(featureX, y, floor, floors) }
                if style == 1 { balcony(featureX, y, w * 0.39) }
                if style == 2 {
                    // Subpixel floor trims are omitted from distant rows.
                    part(x, y, 56.18, w, 0.18, 0.76, ledge, .steel, detail: true)
                } else if pick(3) == 0 {
                    airConditioner(x + w * 0.29, y + 0.34)
                }
            }
            if pick(4) == 0 { tank(x, roof + 0.46) }
            else { part(x + 2, roof + 1.3, 47, 5.1, 1.8, 4.3, 0x616975) }
        }
    }

    // The blank return wall on each corner faces oncoming traffic. Keeping
    // the display on that wall leaves balconies and escape stairs clear.
    private func cornerBoard(variation: Int, roof: Float) {
        let panel: Panel
        switch district {
        case .downtown: panel = [.sunset, .apex, .orbit, .apex][variation % 4]
        case .midtown: panel = variation.isMultiple(of: 3) ? .sunset : .orbit
        case .westEnd: panel = .tach
        case .skylineEast: panel = .rail
        case .port: panel = .ocean
        }
        // Clear the signal crossbars on the main avenues without protruding
        // above short warehouses at the port.
        let y = min(roof - 3.38, district == .downtown ? 15.2 : 12.9)
        part(47.5, y, 56.29, 16.1, 6.25, 0.71, steel)
        part(47.5, y, 56.71, 15.6, 5.85, 0.14, panel.accent, .sign, -panel.row)
        for sign: Float in [-1, 1] {
            part(47.5, y + sign * 3.07, 56.73, 16.12, 0.11, 0.21, panel.accent, .lightStrip, detail: true)
        }
    }

    private func bladeSign(_ x: Float, variation: Int) {
        let panel: Panel
        let alt = variation.isMultiple(of: 2)
        switch district {
        case .downtown: panel = [.neon, .club, .nova, .hifi][variation % 4]
        case .midtown: panel = alt ? .hotel : .club
        case .westEnd: panel = alt ? .turbo : .diner
        case .skylineEast: panel = alt ? .nova : .club
        case .port: panel = alt ? .quay : .turbo
        }
        let width: Float = district == .port || district == .westEnd ? 1.68 : 2.27
        let height = width * 4
        let y = 4.98 + height / 2
        part(x, y, 58.37, width, height, 0.47, panel.accent, .sign, -panel.row, turn: 1)
        part(x, y, 58.38 + width / 2, 0.48, height, 0.08, steel)
        for sign: Float in [-1, 1] {
            part(x, y + sign * height * 0.35, 56.65, 0.25, 0.23, 1.66, steel)
        }
    }

    private func storefront(_ x: Float, _ w: Float, fin: Bool = false) {
        let styleBook = profile
        let accent = styleBook.colors[pick(styleBook.colors.count)]
        let name = styleBook.stores[pick(styleBook.stores.count)]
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
        if district != .skylineEast && district != .port && pick(3) != 0 {
            part(x, 3.2, 57.15, w - 1.25, 0.13, 2, accent, .canvas, name, riseZ: -0.29)
            part(x, 2.8, 58.13, w - 1.25, 0.29, 0.11, accent, .canvas, name)
        } else {
            part(x, 3.42, 56.92, w - 1.1, 0.16, 1.6, steel)
            part(x, 3.34, 57.61, w - 1.4, 0.08, 0.13, 0xffd88e, .lamp)
        }
        // Projecting signs are readable along the direction of travel.
        if pick(3) == 0 && !fin {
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
        let floors = district == .port ? 9 + pick(11) : district == .skylineEast ? 26 + pick(14) : 15 + pick(25)
        let h = Float(floors) * 3.4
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
        let spire = pick(3) == 0
        let tint = profile.colors[variant]
        let top = h + crown
        // The ribs on the road-facing corner are visible even from low
        // driving angles where the upper floors are outside the frame.
        if variant == 2 || district == .skylineEast {
            let outerX = x + (x > 0 ? 1 : -1) * (w / 2 + 0.25)
            let outerZ = z + (z > 0 ? 1 : -1) * (w / 2 + 0.25)
            part(outerX, h * 0.56, outerZ, 0.66, h * 0.88, 0.66, tint, .lightStrip)
        }
        if district == .skylineEast || district == .downtown {
            part(x, h + 0.47, z, w + 0.7, 0.46, w + 0.7, tint, .lightStrip)
        }
        if spire {
            part(x, top + 1.55, z, w * 0.46, 3.12, w * 0.46, steel)
            part(x, top + 3.26, z, w * 0.46, 0.49, w * 0.46, tint, .lightStrip)
            part(x, top + 4.59, z, w * 0.23, 2.41, w * 0.23, steel)
            part(x, top + 9, z, 0.54, 7, 0.54, trim)
            part(x, top + 12.5, z, 0.75, 0.81, 0.75, 0xff432d, .lamp)
        } else if variant == 0 || district == .midtown {
            part(x, top - 0.72, z, w * 0.73, 0.58, w * 0.73, tint, .lightStrip)
        }
    }

    private func street() {
        for u: Float in [-36, 0, 36] {
            part(u, 4.12, 61.8, 0.2, 7.94, 0.2, steel, round: true)
            part(u, 0.71, 61.8, 0.39, 1.1, 0.39, steel, round: true)
            part(u, 8, 63.32, 0.15, 0.16, 3.2, steel, riseZ: 0.11)
            part(u, 8.12, 65, 0.62, 0.21, 1.33, steel)
            part(u, 8, 65, 0.56, 0.09, 1.24, profile.light, .lamp)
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

    private func cables(lanterns: Bool) {
        // Span both sides of a 24 m road. The end posts coincide with the
        // paired lamps; adjacent segments share the exact same endpoint.
        let lift: Float = lanterns ? 2.8 : 0
        for u: Float in [-36, 36] {
            for z: Float in [61.8, 88.2] {
                part(u, 9 + lift * 0.5, z, 0.13, 2.1 + lift, 0.13, steel, detail: !lanterns)
            }
            for j in 0..<2 {
                let sag: Float = j == 0 ? 1.12 : 1.86
                func height(_ t: Float) -> Float { 10 + lift - sag * 4 * t * (1 - t) }
                for i in 0..<10 {
                    let a = height(Float(i) / 10)
                    let b = height(Float(i + 1) / 10)
                    part(u, (a + b) / 2, 61.8 + (Float(i) + 0.5) * 2.64,
                         0.042, 0.042, 2.64, 0x20232b, .polymer, riseZ: (b - a) / 2.64,
                         detail: !lanterns || j == 0)
                    if lanterns && j == 1 && i > 0 {
                        let v = 61.8 + Float(i) * 2.64
                        let gold = (i + (u > 0 ? 0 : 1)).isMultiple(of: 3)
                        let color = gold ? 0xffb636 : 0xff3421
                        let h: Float = gold ? 1.12 : 1.47
                        part(u, a - h * 0.5, v, 0.92, h, 0.92, color, .paper, round: true, motion: .lantern)
                        // Only the brass downlights enter the local light grid.
                        if gold { part(u, a - h, v, 0.4, 0.08, 0.4, 0xc76b26, .lamp, motion: .lantern) }
                    }
                }
            }
        }
    }
}

// A landmark is built once in its own street-centred coordinate space. All
// parts use the same instances, signs, reflection pass and light grid as shops.
extension CityArchitecture {
    private func marquee(_ site: CitySite, y: Float, width: Float, height: Float, color: Int) {
        // Both broad faces carry type, so a single piece serves both approaches.
        part(0, y, 0, width, height, 0.56, color, .sign, Self.shops.count + site.rawValue)
    }

    private func beam(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float,
                      at z: Float, width: Float, color: Int, surface: CityPart.Surface = .steel,
                      motion: CityPart.Motion = .fixed, pivot: Float = 0) {
        let slope = (y2 - y1) / (x2 - x1)
        let height = width * sqrt(1 + slope * slope)
        part((x1 + x2) / 2, (y1 + y2) / 2, z, abs(x2 - x1), height, width, color, surface,
             riseX: slope, motion: motion, pivot: pivot)
    }

    private func downlights(_ y: Float, color: Int) {
        for x: Float in [-8, 0, 8] {
            part(x, y, 0, 1.8, 0.13, 0.44, color, .lamp)
        }
    }

    /// A revolving double rim and sixteen independently level cabins.
    /// Both A-frames stand on the footpaths behind the arcade entrance.
    private func observationWheel() {
        let hub: Float = 37, z: Float = -48
        let blue = 0x2fd5ff, pink = 0xff236e
        for face: Float in [-1, 1] {
            let plane = z + face * 1.87
            for s: Float in [-1, 1] {
                let x = s * 15.6
                part(x, 6, plane, 1.54, 12, 1.46, 0x48527a)
                part(x, 0.85, plane, 2.24, 1.7, 2.26, 0x93809f, .cementTrim)
                part(x, 6.4, plane + face * 0.76, 0.21, 9.5, 0.11, pink, .lightStrip)
                beam(x, 11.45, 0, hub, at: plane, width: 0.91, color: 0x657194)
                beam(x, 11.45, 0, hub, at: plane + face * 0.5,
                     width: 0.17, color: 0x7657cf, surface: .lightStrip)
            }
            part(0, hub, plane + face * 0.54, 2.13, 2.13, 0.22, blue, .lightStrip)
            part(0, hub, plane + face * 0.73, 1.5, 1.5, 0.24, 0x221333)
            part(0, hub, plane + face * 0.88, 0.84, 0.84, 0.12, pink, .lightStrip)
        }
        part(0, hub, z, 1.79, 1.79, 4.33, 0x3f3751)
        let step = Float.pi / 16
        for i in 0..<32 {
            let a = Float(i) * step
            let b = Float(i + 1) * step
            for radius: Float in [12.7, 14.85] {
                beam(radius * cos(a), hub + radius * sin(a), radius * cos(b), hub + radius * sin(b),
                     at: z, width: radius < 14 ? 0.16 : 0.29,
                     color: radius < 14 ? pink : blue, surface: .lightStrip, motion: .wheel, pivot: hub)
            }
            if i.isMultiple(of: 2) {
                // Offset the radial beams by half a division to keep even
                // the steepest sheared prism well away from a vertical line.
                let angle = a + step * 0.5
                let dx = cos(angle), dy = sin(angle)
                beam(0, hub, 16.25 * dx, hub + 16.25 * dy, at: z, width: 0.13,
                     color: i.isMultiple(of: 4) ? 0xcb42b2 : 0x3785cb, surface: .lightStrip,
                     motion: .wheel, pivot: hub)
                part(16.37 * dx, hub + 16.37 * dy, z, 2.32, 2.06, 2.65,
                     i.isMultiple(of: 4) ? pink : blue, .gondola, motion: .cabin, pivot: hub)
            }
        }
    }

    /// Eastbound trains emerge from the lit tunnel mouths in Skyline East.
    /// The concrete deck is higher than the highest driving camera.
    private func elevatedLine(street: Float) {
        let z: Float = -28, cyan = 0x3cd9ff
        part(75, 16.98, z, 39, 1.29, 4.53, 0x486583, .cementTrim)
        for s: Float in [-1, 1] {
            let x = 75 + s * 17.9
            part(x, 16.86, z, 2.42, 2.37, 6.03, 0x7895ae)
            part(x, 20, z, 2.37, 5.72, 5.99, 0x12172c)
            part(x, 22.74, z, 2.74, 0.62, 6.42, 0x5187a6)
            part(x - s * 1.26, 20.13, z, 0.27, 4.91, 4.93, 0x0a1021, .enamel)
            for face: Float in [-1, 1] {
                part(x, 20, z + face * 3.09, 0.32, 5.41, 0.19, cyan, .lightStrip)
                beam(75 + s * 18, 12.86, 75 + s * 13.7, 16.5, at: z + face * 1.76,
                     width: 0.62, color: 0x6699b6)
            }
            part(75, 17.42, z + s * 2.32, 36, 0.18, 0.15, cyan, .lightStrip)
            part(75, 17.64, z + s * 0.87, 37, 0.23, 0.23, 0x7f899a)
        }
        for s: Float in [-1, 1] {
            let x = 75 + s * 6.6
            part(x, 19.83, z, 12.97, 3.49, 3.47, 0xc9ebf6, .carriage,
                 motion: .train, pivot: street)
            part(x, 21.74, z, 9.31, 0.35, 2.78, 0x33768f, motion: .train, pivot: street)
            part(x, 17.91, z, 11.42, 0.35, 2.47, 0x17344f, motion: .train, pivot: street)
            for face: Float in [-1, 1] {
                part(x, 18.68, z + face * 1.77, 12.94, 0.17, 0.1, 0x18bdff, .lightStrip,
                     motion: .train, pivot: street)
                part(x + s * 6.45, 18.94, z + face * 1.3, 0.22, 0.22, 0.61,
                     s > 0 ? 0xc9fdff : 0xff3f31, .lightStrip, motion: .train, pivot: street)
            }
        }
    }

    /// A lattice boom and container slung above the road into the port.
    private func dockCrane() {
        let z: Float = 46
        let orange = 0xe46121, gold = 0xff9629
        for s: Float in [-1, 1] {
            let v = z + s * 1.58
            part(59.68, 13.73, v, 1.1, 27.46, 1.07, orange, .enamel)
            part(59.68, 1.4, v, 1.7, 2.8, 1.76, 0x55454c, .cementTrim)
            beam(59.68, 16.07, 68.42, 24.8, at: v, width: 0.66, color: orange, surface: .enamel)
            for h: Float in [24.76, 27.66] {
                part(70, h, v, 25, 0.54, 0.51, orange, .enamel)
            }
            for i in 0..<9 {
                let x = 57.5 + Float(i) * 2.77
                let up = i.isMultiple(of: 2)
                beam(x, up ? 24.76 : 27.66, x + 2.77, up ? 27.66 : 24.76,
                     at: v, width: 0.25, color: 0xe47b2e, surface: .enamel)
            }
            part(70, 24.7, v + s * 0.29, 25, 0.13, 0.12, gold, .lightStrip)
            part(76 + s * 2.53, 22.32, z, 0.11, 4.53, 0.11, 0x48515a)
            part(76 + s * 2.53, 24.56, z, 0.88, 0.83, 3.91, 0x7c848a)
        }
        part(60, 27.95, z, 1.22, 0.49, 1.22, 0xff4426, .lamp)
        part(76, 20.17, z, 7, 0.35, 2.71, gold, .enamel)
        part(76, 18.56, z, 6.57, 2.87, 2.56, 0x216e95, .enamel)
        for i in -7...7 {
            part(76 + Float(i) * 0.41, 18.56, z, 0.16, 2.7, 2.74, 0x37809a)
        }
        for s: Float in [-1, 1] {
            part(76 + s * 3.17, 18.56, z, 0.22, 2.87, 2.85, 0x86c8d9)
            part(76 + s * 2.94, 17.36, z, 0.46, 0.17, 2.79, gold, .lightStrip)
        }
        part(76, 18.6, z, 4.72, 1.18, 2.79, 0x2ca5cb, .sign, 23)
    }

    /// A three-bay arcade marquee with a stepped, backlit pixel crown.
    private func arcade() {
        let pink = 0xff2775, blue = 0x1cd4ff
        for s: Float in [-1, 1] {
            let x = s * 15.5
            part(x, 5.4, 0, 2.3, 10.8, 2.6, 0x3b2656, .enamel)
            part(x, 0.64, 0, 2.7, 1.22, 3, 0x543955, .cementTrim)
            part(x, 10.65, 0, 2.75, 0.4, 3.3, blue, .lightStrip)
            for z: Float in [-1.36, 1.36] {
                for dx: Float in [-0.71, 0.71] {
                    part(x + dx, 5.76, z, 0.16, 8.4, 0.2, pink, .lightStrip)
                }
            }
            for i in 0..<3 {
                let x0 = s * (10.9 + Float(i) * 1.22)
                for sign: Float in [-1, 1] {
                    beam(x0, 8.8, x0 + s * 0.62, 8.8 + sign * 0.83,
                         at: 0, width: 0.27, color: blue, surface: .lightStrip)
                }
            }
        }
        part(0, 7.32, 0, 31, 0.56, 1.6, 0x282244)
        part(0, 7.65, 0, 31, 0.13, 1.64, pink, .lightStrip)
        part(0, 10.11, 0, 31, 0.47, 1.6, 0x34214c)
        part(0, 10.4, 0, 31, 0.15, 1.69, blue, .lightStrip)
        marquee(.arcade, y: 8.79, width: 19.7, height: 2.15, color: pink)
        for step in -4...4 {
            let height: Float = [3.4, 2.4, 1.4, 1.95, 2.66][abs(step)]
            let x = Float(step) * 1.12
            part(x, 10.46 + height / 2, 0, 1.08, height, 0.78, 0x882d78, .enamel)
            part(x, 10.5 + height, 0, 1.1, 0.38, 0.82, pink, .lightStrip)
        }
        downlights(6.99, color: 0xf460c2)
    }

    /// Faceted triangular ribs with violet and gold edges over the avenue.
    private func prism() {
        let gold = 0xffba52, violet = 0xa36aff
        for i in -1...1 {
            let z = Float(i) * 4.6
            let peak: Float = i == 0 ? 19 : 15.8
            for s: Float in [-1, 1] {
                let x = s * 15.65
                part(x, 4.15, z, 1.25, 8.3, 1.24, 0xbdad8e, .cementTrim)
                part(x, 0.73, z, 1.85, 1.46, 1.8, 0x62516c, .enamel)
                part(x - s * 0.68, 4.76, z, 0.15, 6.61, 0.93, gold, .lightStrip)
                beam(x, 8, 0, peak, at: z, width: 0.95, color: 0xa69cb0)
                beam(x, 7.46, 0, peak - 0.54, at: z, width: 0.2,
                     color: i == 0 ? gold : violet, surface: .lightStrip)
            }
        }
        for s: Float in [-1, 1] {
            part(s * 6.9, 11.94, 0, 0.13, 4.23, 0.13, 0xffbf65, .lightStrip)
        }
        marquee(.prism, y: 8.85, width: 16.2, height: 2.03, color: 0x8e5dec)
        downlights(7.8, color: 0xd19dff)
    }

    /// A bronze station clock in a riveted steel span. The dial is one
    /// enamelled face shaded on both sides, without a separate texture.
    private func clockworks() {
        let bronze = 0xaf7436, brass = 0xffc163
        for s: Float in [-1, 1] {
            let x = s * 15.38
            part(x, 5.02, 0, 2.55, 10.04, 2.55, 0x853f2a, .cementTrim)
            for h: Float in [0.51, 1.21, 7.95, 9.91] {
                part(x, h, 0, 2.97, 0.48, 2.93, bronze, .enamel)
            }
            part(x, 10.71, 0, 1.2, 1.12, 1.2, brass, .lamp)
            part(x, 11.29, 0, 1.58, 0.17, 1.58, steel)
            for i in 0..<4 {
                let start = s * (6.8 + Float(i) * 1.81)
                let up = i.isMultiple(of: 2)
                beam(start, up ? 7.59 : 9.64, start + s * 1.81, up ? 9.64 : 7.59,
                     at: 0, width: 0.29, color: bronze, surface: .enamel)
            }
        }
        part(0, 7.3, 0, 31, 0.66, 1.85, 0x684731)
        part(0, 9.9, 0, 31, 0.58, 1.8, bronze, .enamel)
        part(0, 10.25, 0, 29, 0.16, 1.88, brass, .lightStrip)
        marquee(.clockworks, y: 8.59, width: 13.6, height: 1.94, color: 0xd57931)
        part(0, 13.99, 0, 7.5, 7.5, 1.9, bronze, .enamel)
        part(0, 13.99, 0, 7.1, 7.1, 2.03, brass, .clock)
        part(0, 17.79, 0, 7.97, 0.35, 2.3, bronze, .enamel)
        for s: Float in [-1, 1] {
            beam(s * 6.8, 10.3, s * 3.75, 14.17, at: 0, width: 0.47, color: bronze)
        }
        downlights(6.94, color: 0xffbc63)
    }

    /// A glass concourse carried on paired, illuminated diagonal trusses.
    private func skybridge() {
        let cyan = 0x2ce9f6
        for s: Float in [-1, 1] {
            let x = s * 15.9
            part(x, 7.25, 0, 2.64, 14.5, 5.6, 0x28627a, .glass, 471)
            for z: Float in [-2.94, 2.94] {
                part(x, 7.3, z, 3.24, 14.6, 0.26, 0x476575)
                part(x, 7.3, z * 1.07, 0.44, 14.6, 0.19, cyan, .lightStrip)
            }
        }
        part(0, 11.84, 0, 38.8, 3.2, 4.98, 0x396b81, .glass, 837)
        for y: Float in [10, 13.7] {
            part(0, y, 0, 38.8, 0.54, 5.51, 0x456c7c)
            for z: Float in [-2.81, 2.81] {
                part(0, y, z, 38.8, 0.17, 0.13, cyan, .lightStrip)
            }
        }
        for i in 0..<8 {
            let x = -14.55 + Float(i) * 3.64
            let up = i.isMultiple(of: 2)
            for z: Float in [-2.58, 2.58] {
                beam(x, up ? 10.16 : 13.57, x + 3.64, up ? 13.57 : 10.16, at: z,
                     width: 0.26, color: 0xaae4e9, surface: .enamel)
            }
        }
        marquee(.skybridge, y: 8.68, width: 15.15, height: 2.1, color: 0x17a5c2)
        downlights(7.6, color: 0x68e8ff)
    }

    /// Painted gantry crane, suspended trolley and hazard bands.
    private func docks() {
        let orange = 0xf27727, amber = 0xff9828
        for s: Float in [-1, 1] {
            let x = s * 15.54
            for z: Float in [-1.96, 1.96] {
                part(x, 8.34, z, 1.3, 16.68, 1.45, orange, .enamel)
                part(x, 1.55, z, 2.37, 3.1, 2.22, 0x272933)
                for y: Float in [0.72, 1.77, 2.82] {
                    part(x, y, z, 2.44, 0.37, 2.29, amber, .lightStrip)
                }
                beam(x, 6.11, s * 9.11, 12.11, at: z, width: 0.69, color: orange, surface: .enamel)
            }
            part(x, 16.77, 0, 2.19, 0.42, 6.19, steel)
            part(x, 17.14, 0, 0.65, 0.42, 0.65, 0xff3623, .lamp)
            part(s * 4.3, 11.13, 0, 0.18, 2.18, 0.18, steel)
        }
        for y: Float in [12.29, 15.03] {
            part(0, y, 0, 34.2, 0.81, 4.98, orange, .enamel)
            part(0, y - 0.41, 0, 34.4, 0.18, 5.04, 0xff8b22, .lightStrip)
        }
        for i in 0..<12 {
            let x = -15.54 + Float(i) * 2.59
            let up = i.isMultiple(of: 2)
            beam(x, up ? 12.6 : 14.7, x + 2.59, up ? 14.7 : 12.6, at: 0,
                 width: 0.28, color: orange, surface: .enamel)
        }
        part(9.6, 10.56, 0, 3.74, 2.7, 3.91, 0x346272, .glass, 614)
        part(9.6, 9.17, 0, 3.89, 0.27, 4.03, orange, .enamel)
        marquee(.docks, y: 8.83, width: 13.79, height: 2.45, color: 0xee7915)
        downlights(7.57, color: 0xff933d)
    }
}
