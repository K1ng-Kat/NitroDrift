import Foundation

@main
struct CityMapTest {
    static func main() {
        for side in [260.0, 320, 380, 768, 1000] {
            let map = CityMapGeometry(size: CGSize(width: side, height: side))
            precondition(map.point(0, 0) == CGPoint(x: side / 2, y: side / 2))
            for coordinate in CityMapGeometry.roads {
                for end in [-520.0, 520] {
                    for point in [map.point(end, coordinate), map.point(coordinate, end)] {
                        precondition(point.x >= 13 && point.y >= 13 && point.x <= side - 13 && point.y <= side - 13)
                    }
                }
            }
        }
        // Even three rivals in the same lane should remain distinguishable.
        for side in [58.0, 78, 260, 400, 768] {
            let size = CGSize(width: side, height: side)
            let center = CGPoint(x: side / 2, y: side / 2)
            let radius = side < 100 ? 3.0 : 4.8
            let clearance = side < 100 ? 13.0 : 23.0
            for step in 0..<360 {
                let a = Double(step) * .pi / 180
                let point = CGPoint(x: center.x + cos(a), y: center.y + sin(a))
                var occupied = [CGPoint]()
                for _ in 0..<3 {
                    let p = CityMapGeometry.rivalPin(point, car: center, clearance: clearance,
                                                     dot: radius, size: size, occupied: occupied)
                    precondition(hypot(p.x - center.x, p.y - center.y) > clearance - 0.1)
                    for other in occupied { precondition(hypot(p.x - other.x, p.y - other.y) > 2 * radius) }
                    occupied.append(p)
                }
            }
        }
        let focus = CGPoint(x: -382, y: 452)
        let local = CityMapGeometry(size: CGSize(width: 58, height: 58), focus: focus)
        let car = local.point(focus.x, focus.y)
        for index in 0..<360 {
            let angle = Double(index) * .pi / 180
            for p in local.arrow(at: car, heading: angle, radius: 8) {
                precondition(hypot(p.x - 29, p.y - 29) < 8.01)
            }
        }
        precondition(local.arrow(at: car, heading: 0, radius: 8)[0].y < car.y)
        precondition(local.arrow(at: car, heading: .pi / 2, radius: 8)[0].x > car.x)
        precondition(CityDistrict.at(x: 0, z: 35) == .downtown)
        precondition(CityDistrict.at(x: -150, z: 0) == .westEnd)
        precondition(CityDistrict.at(x: 0, z: -150) == .midtown)
        precondition(CityDistrict.at(x: 150, z: -150) == .skylineEast)
        precondition(CityDistrict.at(x: 150, z: 150) == .port)
        print("PASS: all city streets fit, district boundaries and all 360 minimap headings")
    }
}
