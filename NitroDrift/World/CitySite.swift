import Foundation

/// A single source for map pins, discovery triggers and the actual scenery.
/// Each point lies on the centreline of a north/south street.
enum CitySite: Int, CaseIterable, Identifiable {
    case arcade, prism, clockworks, skybridge, docks

    var id: Int { rawValue }
    var x: Double { address.x }
    var z: Double { address.z }
    var name: String { address.name }

    private var address: (name: String, x: Double, z: Double) {
        switch self {
        case .arcade: return ("Neon Arcade", 0, -75)
        case .prism: return ("Prism Gate", 0, -225)
        case .clockworks: return ("Clockworks", -300, 75)
        case .skybridge: return ("Skybridge", 300, -225)
        case .docks: return ("Dock Nine", 300, 225)
        }
    }
}
