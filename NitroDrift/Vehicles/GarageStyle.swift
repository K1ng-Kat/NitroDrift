import Foundation
import Combine

/// Cosmetic selections are independent of the shared performance upgrades.
struct GarageLook: Codable, Equatable {
    enum Rims: String, Codable, CaseIterable {
        case stock, black, pearl, gold, copper, blue
    }
    enum Neon: String, Codable, CaseIterable {
        case off, cyan, violet, pink, amber, lime
    }
    enum Wing: String, Codable, CaseIterable {
        case stock, aero, race
    }
    enum Finish: String, Codable, CaseIterable {
        case gloss, satin, matte
    }
    // Stable shader IDs also keep the saved pattern independent of picker order.
    enum Wrap: Int, Codable, CaseIterable {
        case stock = 0, twin = 1, offset = 2, slash = 3, fade = 4, grid = 5
        case strobe = 6, arrow = 7, eclipse = 8

        static func prize(_ cup: GPCup) -> GarageLook.Wrap {
            switch cup {
            case .neon: return .strobe
            case .harbor: return .arrow
            case .crown: return .eclipse
            }
        }

        var prizeCup: GPCup? { GPCup.allCases.first { Self.prize($0) == self } }

        var title: String {
            switch self {
            case .stock: return "Stock"
            case .twin: return "Twin"
            case .offset: return "Offset"
            case .slash: return "Slash"
            case .fade: return "Fade"
            case .grid: return "Grid"
            case .strobe: return "Strobe"
            case .arrow: return "Arrow"
            case .eclipse: return "Eclipse"
            }
        }
    }
    enum Accent: String, Codable, CaseIterable {
        case pearl, carbon, cyan, lime, amber, pink
    }
    struct Plate: Codable, Equatable {
        enum Theme: String, Codable, CaseIterable {
            case stock, pulse, alpine, solar, circuit, vice
        }
        let text: String
        let theme: Theme

        // Match the six physical character slots. Filter the same way on
        // keyboard entry, paste and restore, including on a preset load.
        static func normalize(_ value: String) -> String {
            let bytes = value.utf8.lazy.compactMap { byte -> UInt8? in
                switch byte {
                case 48...57, 65...90: return byte
                case 97...122: return byte - 32
                default: return nil
                }
            }
            return String(decoding: bytes.prefix(6), as: UTF8.self)
        }

        init(_ text: String = "NITRO", theme: Theme = .stock) {
            let value = Self.normalize(text)
            self.text = value.isEmpty ? "NITRO" : value
            self.theme = theme
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(try values.decode(String.self, forKey: .text),
                      theme: (try? values.decode(Theme.self, forKey: .theme)) ?? .stock)
        }
    }

    var rims: Rims = .stock
    var neon: Neon = .off
    var wing: Wing = .stock
    var finish: Finish = .gloss
    var wrap: Wrap = .stock
    var accent: Accent = .pearl
    var plate = Plate()
}

extension GarageLook {
    // Older garages contain the four original keys. Preserve every equipped
    // part without requiring a reset or a separate save migration on launch.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        rims = try values.decode(Rims.self, forKey: .rims)
        neon = try values.decode(Neon.self, forKey: .neon)
        wing = try values.decode(Wing.self, forKey: .wing)
        finish = try values.decode(Finish.self, forKey: .finish)
        wrap = try values.decodeIfPresent(Wrap.self, forKey: .wrap) ?? .stock
        accent = try values.decodeIfPresent(Accent.self, forKey: .accent) ?? .pearl
        plate = (try? values.decode(Plate.self, forKey: .plate)) ?? Plate()
    }
}

extension CarPaint: Codable {}

final class GarageStyle: ObservableObject {
    enum Tab { case tune, style, wraps, plates }
    struct Preset: Codable, Equatable {
        let paint: CarPaint
        let look: GarageLook
    }

    static let slots = 0..<3
    static let shared = GarageStyle()
    @Published var tab: Tab = .tune
    @Published private(set) var revision = 0
    private var looks: [Int: GarageLook] = [:]
    @Published private var presets: [Int: [Int: Preset]] = [:]
    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        if let data = store.data(forKey: "garage.looks.v1"),
           let saved = try? JSONDecoder().decode([Int: GarageLook].self, from: data) {
            looks = saved
        }
        if let data = store.data(forKey: "garage.presets.v1"),
           let saved = try? JSONDecoder().decode([Int: [Int: Preset]].self, from: data) {
            presets = saved
        }
    }

    func look(for car: CarStyle) -> GarageLook {
        looks[car.rawValue] ?? GarageLook()
    }

    func set(_ look: GarageLook, for car: CarStyle) {
        guard look != self.look(for: car) else { return }
        looks[car.rawValue] = look
        if let data = try? JSONEncoder().encode(looks) {
            store.set(data, forKey: "garage.looks.v1")
        }
        revision &+= 1
    }

    func preset(slot: Int, for car: CarStyle) -> Preset? {
        presets[car.rawValue]?[slot]
    }

    func save(slot: Int, for car: CarStyle, paint: CarPaint) {
        guard Self.slots.contains(slot) else { return }
        presets[car.rawValue, default: [:]][slot] = Preset(paint: paint, look: look(for: car))
        savePresets()
    }

    func remove(slot: Int, for car: CarStyle) {
        presets[car.rawValue]?[slot] = nil
        savePresets()
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) {
            store.set(data, forKey: "garage.presets.v1")
        }
    }
}
