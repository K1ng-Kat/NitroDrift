import Foundation

/// Lens IDs are red (0), amber (1), green (2). The city material uses the
/// existing simulation clock, including pause, rather than a wall timer.
final class CitySignals {
    private(set) var lenses: SIMD2<Float> = [0, 2] // horizontal, vertical
    private var elapsedSinceUpdate = 0.0

    static func isGreen(vertical: Bool, at time: Double) -> Bool {
        let t = time.truncatingRemainder(dividingBy: 24)
        return vertical ? (t < 10) : (t >= 12 && t < 22)
    }

    func update(time: Double, delta: Double) {
        elapsedSinceUpdate += delta
        guard elapsedSinceUpdate >= 0.30 else { return }
        elapsedSinceUpdate = 0
        let phase = time.truncatingRemainder(dividingBy: 24)
        func lens(vertical: Bool) -> Float {
            if Self.isGreen(vertical: vertical, at: time) { return 2 }
            let amber = vertical ? (phase >= 10 && phase < 12)
                                 : (phase >= 22 && phase < 24)
            return amber ? 1 : 0
        }
        lenses = [lens(vertical: false), lens(vertical: true)]
    }
}
