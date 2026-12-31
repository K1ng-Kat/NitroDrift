import Foundation

/// Count distinct game updates that reached the main camera. A skipped
/// update never counts. A repeated render of the same update counts once.
/// The caller holds the lock protecting the frame's camera and lighting.
struct FrameProgress {
    private var pending = false
    private(set) var total = 0

    mutating func submit() { pending = true }
    mutating func draw() {
        guard pending else { return }
        pending = false
        total += 1
    }
}

/// Use the rate of distinct rendered updates for feedback.
/// Only change the 3D drawable size. SwiftUI and touch coordinates stay native.
struct FrameBudget {
    static func targetFPS(highFrameRate: Bool, displayMaximum: Int, driving: Bool,
                          paused: Bool, lowPower: Bool, pressure: Int) -> Int {
        if paused { return 20 }
        if !driving || lowPower || pressure >= 2 { return 30 }
        let limit = displayMaximum > 0 ? displayMaximum : 60
        return min(highFrameRate ? 120 : 60, limit)
    }

    private(set) var level = 0
    private var slowWindows = 0
    private var fastWindows = 0
    private var slowMenuWindows = 0
    private var nextRise = 0.0
    private var lastReserveExit = -Double.infinity
    private var reserveHold = 24.0

    // Keep the normal four steps for short stalls and high-refresh tuning.
    // The last step is reserved for sustained misses at the normal floor.
    private static let scales = [1.0, 0.89, 0.79, 0.70, 0.58]
    private static let reserve = scales.count - 1
    private static let normalFloor = reserve - 1
    var multiplier: Double { Self.scales[level] }

    // CityVisuals.waterFilm blends puddle LOD 0.44 with a roughness term
    // at most 1.13 times the height factor. Its last tap adds 1.1. Keep
    // both sides of trilinear interpolation, including mip zero.
    static func mirrorMipCount(height: Int) -> Int {
        let factor = min(3.6, max(1.0, log2(Double(max(1, height)) * 0.011)))
        return 1 + Int(ceil(1.13 * factor + 1.1))
    }

    mutating func observe(fps: Double, target: Int, now: Double, minimum: Int, driving: Bool,
                          menu: Bool = false) {
        // A stable 30 Hz menu says nothing about available headroom. Two
        // consecutive misses of even that lower cap do predict a slow start.
        // Seed the first driving frame without resizing the menu itself.
        let slowEntry = driving && target >= 60 && slowMenuWindows >= 2
        if menu && fps > 0 && fps < Double(target) * 0.8 {
            slowMenuWindows = min(2, slowMenuWindows + 1)
        } else {
            slowMenuWindows = 0
        }
        let floor = slowEntry ? Self.normalFloor : min(Self.normalFloor, max(0, minimum))
        if level < floor {
            level = floor
            slowWindows = 0
            fastWindows = 0
            nextRise = now + 18
            return
        }
        // Pauses and missed samples must not trigger quality changes.
        guard driving, fps > 0, target > 0 else {
            slowWindows = 0
            fastWindows = 0
            return
        }
        // A 120 Hz request should never spend the emergency margin simply
        // because ProMotion settled at 60 Hz. Apply that same rule on exit
        // so 60 stable frames/s can buy back the normal resolution floor.
        let baseline = Double(min(60, target))
        let ratio = fps / Double(target)
        let overloaded = level < Self.normalFloor ? ratio < 0.88 : fps < 0.80 * baseline
        let stable = level == Self.reserve ? fps > 0.97 * baseline : ratio > 0.97
        slowWindows = overloaded ? slowWindows + 1 : 0
        fastWindows = stable ? fastWindows + 1 : 0
        let severe = level < Self.normalFloor && ratio < 0.63
        if level < Self.reserve && (slowWindows >= 2 || severe) {
            // At 20 FPS on a 60 Hz display even half the current pixel
            // count cannot reach the target. Avoid allocating three sets
            // of film and mirror textures in rapid succession.
            if level < Self.normalFloor && fps < 30 && ratio < 0.40 {
                level = Self.normalFloor
            } else {
                level += 1
            }
            slowWindows = 0
            fastWindows = 0
            // If a recovery probe immediately saturated the GPU, back off
            // before trying again. A new slowdown later gets the short hold.
            if level == Self.reserve {
                reserveHold = now - lastReserveExit <= 8 ? min(96, reserveHold * 2) : 24
            }
            nextRise = now + (level == Self.reserve ? reserveHold : 24)
        } else if level > floor && fastWindows >= 8 && now >= nextRise {
            if level == Self.reserve { lastReserveExit = now }
            level -= 1
            slowWindows = 0
            fastWindows = 0
            nextRise = now + 18
        }
    }

    func scale(width: Double, height: Double, native: Double, pixels: Double) -> Double {
        let area = width * height
        guard area > 0 else { return native }
        let cap = min(native, sqrt(pixels / area))
        // Quantize to keep fractional layout changes from reallocating targets.
        return min(native, max(min(1.0, cap), (cap * multiplier * 64).rounded(.down) / 64))
    }
}
