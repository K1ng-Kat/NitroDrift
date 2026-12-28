import Foundation

@main
struct FrameBudgetTest {
    static func main() {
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
