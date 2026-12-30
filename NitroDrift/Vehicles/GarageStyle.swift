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

    var rims: Rims = .stock
    var neon: Neon = .off
    var wing: Wing = .stock
    var finish: Finish = .gloss
}

final class GarageStyle: ObservableObject {
    enum Tab { case tune, style }
    static let shared = GarageStyle()
    @Published var tab: Tab = .tune
    @Published private(set) var revision = 0
    private var looks: [Int: GarageLook] = [:]
    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        if let data = store.data(forKey: "garage.looks.v1"),
           let saved = try? JSONDecoder().decode([Int: GarageLook].self, from: data) {
            looks = saved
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
}
