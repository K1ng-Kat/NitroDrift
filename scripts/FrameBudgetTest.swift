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
    }
}
