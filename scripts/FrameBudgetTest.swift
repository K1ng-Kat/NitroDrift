import Foundation

@main
struct FrameBudgetTest {
    static func main() {
        func target(_ enabled: Bool, _ screen: Int, driving: Bool = true, paused: Bool = false,
                    lowPower: Bool = false, pressure: Int = 0) -> Int {
            FrameBudget.targetFPS(highFrameRate: enabled, displayMaximum: screen,
                                  driving: driving, paused: paused, lowPower: lowPower, pressure: pressure)
        }
        precondition(target(false, 120) == 60 && target(true, 120) == 120)
        precondition(target(true, 60) == 60 && target(true, 0) == 60)
        precondition(target(true, 144) == 120 && target(true, 90) == 90)
        precondition(target(true, 120, lowPower: true) == 30)
        precondition(target(true, 120, pressure: 2) == 30)
        precondition(target(true, 120, driving: false) == 30 && target(true, 120, paused: true) == 20)
        var fast = FrameBudget()
        fast.observe(fps: 60, target: 120, now: 2, minimum: 0, driving: true)
        precondition(fast.level == 1, "Adapt to the active 120 FPS target")
        var severe = FrameBudget()
        severe.observe(fps: 17, target: 60, now: 0.75, minimum: 0, driving: true)
        precondition(severe.level == 3, "Severe overload should require only one resize")
        for samples in [[30.0,30.0], [18,30], [30,18], [18,0], [19,21]] {
            var warm = FrameBudget()
            for (i, fps) in samples.enumerated() {
                warm.observe(fps: fps, target: 30, now: Double(i), minimum: 0, driving: false, menu: true)
            }
            precondition(warm.level == 0)
            warm.observe(fps: 0, target: 60, now: 2, minimum: 0, driving: true)
            precondition(warm.level == (samples == [19,21] ? 3 : 0))
            for t in 1...30 {
                warm.observe(fps: 60, target: 60, now: Double(t * 2 + 2), minimum: 0, driving: true)
            }
            precondition(warm.level == 0, "Recover full quality when load settles")
        }
        print("PASS: optional 120 FPS, screen limits, menu and power limits")
        var progress = FrameProgress()
        progress.draw()
        precondition(progress.total == 0)
        for tick in 0..<4_800 {
            progress.submit()
            if tick % 3 != 0 {
                for _ in 0..<5 { progress.draw() }
            }
        }
        precondition(progress.total == 3_200, "Only distinct rendered game updates should count")
        var adaptive = FrameBudget()
        func sample(_ seconds: Int, fps: Double, minimum: Int = 0, driving: Bool = true) {
            adaptive.observe(fps: fps, target: minimum >= 2 ? 30 : 60,
                             now: Double(seconds), minimum: minimum, driving: driving)
        }
        sample(2, fps: 49)
        sample(4, fps: 60)
        precondition(adaptive.level == 0, "Do not resize on a single stutter")
        sample(6, fps: 46)
        sample(8, fps: 46)
        precondition(adaptive.level == 1)
        for t in stride(from: 10, through: 70, by: 2) { sample(t, fps: 30, driving: false) }
        precondition(adaptive.level == 1, "Menus are capped deliberately")
        sample(72, fps: 30, minimum: 2)
        precondition(adaptive.level == 2)
        for t in stride(from: 74, through: 130, by: 2) { sample(t, fps: 30, minimum: 2) }
        precondition(adaptive.level == 2, "Do not increase while hot")
        for t in stride(from: 132, through: 190, by: 2) { sample(t, fps: 60) }
        precondition(adaptive.level == 0, "Restore quality after cooling")
        let budget = 1_600_000.0
        for (w,h,scale) in [(874.0,402.0,3.0),(1366,1024,2),(667,375,2)] {
            let s = adaptive.scale(width: w, height: h, native: scale, pixels: budget)
            precondition(s > 0 && s <= scale && w * h * s * s <= budget)
        }
        print("PASS: frame pacing, thermal floor, recovery and render budgets")
        testSustainedLoad()
        testMirrorLevels()
    }

    private static func testSustainedLoad() {
        for hz in [60, 90, 120] {
            var budget = FrameBudget()
            var seconds = 0.0
            func observe(_ fps: Double, driving: Bool = true) {
                seconds += 2
                budget.observe(fps: fps, target: hz, now: seconds, minimum: 0, driving: driving)
            }
            observe(18)
            let floor = budget.scale(width: 874, height: 402, native: 3, pixels: 2_200_000)
            for _ in 0..<30 { observe(50) }
            precondition(budget.level == 3, "No emergency reduction on a near-60 or half-rate display")
            observe(24)
            observe(0)
            observe(24)
            observe(20, driving: false)
            observe(24)
            precondition(budget.level == 3, "Stalls separated by pauses or missed samples are independent")
            observe(40)
            precondition(budget.level == 4, "A sustained slowdown after a minute should get extra headroom")
            let reserve = budget.scale(width: 874, height: 402, native: 3, pixels: 2_200_000)
            precondition(reserve >= 1 && reserve * reserve < 0.72 * floor * floor)
            precondition(budget.scale(width: 667, height: 375, native: 1, pixels: 1_080_000) == 1)
            for _ in 0..<10 { observe(60) }
            precondition(budget.level == 4, "Avoid rapid repeated reallocations")
            for _ in 0..<2 { observe(60) }
            precondition(budget.level == 3, "Recover from emergency load even when ProMotion settles at 60")
            observe(43)
            observe(44)
            for _ in 0..<12 { observe(60) }
            precondition(budget.level == 4, "Back off if returning to the previous scale immediately saturates the GPU")
            for _ in 0..<12 { observe(60) }
            precondition(budget.level == 3, "A failed recovery probe must not permanently lower quality")
            for _ in 0..<30 { observe(Double(hz)) }
            precondition(budget.level == 0, "Return to the chosen preset after sustained recovery")
        }
        var lowPower = FrameBudget()
        for t in 1...40 {
            lowPower.observe(fps: 30, target: 30, now: Double(t * 2), minimum: 3, driving: true)
        }
        precondition(lowPower.level == 3, "Thermal throttling must not be mistaken for a missed drive budget")
        print("PASS: sustained overload, pause isolation, refresh-rate changes and resolution recovery")
    }

    private static func testMirrorLevels() {
        // Sample heights across phone and tablet drawables. Check against
        // the two extreme materials and the furthest offset in waterFilm.
        for height in 32...2048 {
            let count = FrameBudget.mirrorMipCount(height: height)
            let factor = min(3.6, max(1.0, log2(Double(height) * 0.011)))
            let lastTap = max(0.44, (0.48 + 0.65) * factor) + 1.1
            precondition(Double(count - 1) >= lastTap && Double(count - 2) < lastTap)
        }
        precondition(FrameBudget.mirrorMipCount(height: 350) == 5)
        precondition(FrameBudget.mirrorMipCount(height: 2048) == 7)
        print("PASS: road mirror retains every mip sampled by wet asphalt and puddles")
    }
}
