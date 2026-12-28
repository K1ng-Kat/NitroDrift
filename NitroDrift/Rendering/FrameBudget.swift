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

    var multiplier: Double { [1.0, 0.89, 0.79, 0.70][level] }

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
        let floor = slowEntry ? 3 : min(3, max(0, minimum))
        if level < floor {
            level = floor
            slowWindows = 0
            fastWindows = 0
            nextRise = now + 18
            return
        }
        // Pauses and missed samples must not trigger quality changes.
        guard driving, fps > 0 else {
            slowWindows = 0
            fastWindows = 0
            return
        }
        let ratio = fps / Double(target)
        slowWindows = ratio < 0.88 ? slowWindows + 1 : 0
        fastWindows = ratio > 0.97 ? fastWindows + 1 : 0
        if level < 3 && (slowWindows >= 2 || ratio < 0.63) {
            // At 20 FPS on a 60 Hz display even half the current pixel
            // count cannot reach the target. Avoid allocating three sets
            // of film and mirror textures in rapid succession.
            if fps < 30 && ratio < 0.40 {
                level = 3
            } else {
                level += 1
            }
            slowWindows = 0
            nextRise = now + 24
        } else if level > floor && fastWindows >= 8 && now >= nextRise {
            level -= 1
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
