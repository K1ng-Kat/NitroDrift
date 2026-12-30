import Foundation
@main
struct StreetRouteTest {
    static func main() {
        let sites = CitySite.allCases.map { StreetPoint($0) }
        precondition(sites.count == 5 && sites.allSatisfy { $0 == $0.snapped })
        for i in stride(from: -520, through: 520, by: 53) {
            for j in stride(from: -520, through: 520, by: 47) {
                let a = StreetPoint(Double(i),Double(j))
                for b in sites + [StreetPoint(-a.z,a.x)] {
                    let route = a.path(to: b, heading: 0)
                    precondition(route.first == a.snapped && route.last == b.snapped)
                    for (u,v) in zip(route, route.dropFirst()) {
                        let vertical = u.x == v.x && CityMapGeometry.roads.contains(u.x)
                        let horizontal = u.z == v.z && CityMapGeometry.roads.contains(u.z)
                        precondition((vertical || horizontal) && u != v)
                    }
                }
            }
        }
        let direct = StreetRoute(from: StreetPoint(0,35), to: sites[0], name: "Arcade", heading: 0)
        precondition(direct.meters == 110 && direct.points.count == 2)
        let turn = StreetRoute(from: StreetPoint(0,35), to: StreetPoint(150,-75), name: "Test", heading: 0)
        precondition(turn.meters == 260 && turn.next == 35 && turn.symbol == "arrow.turn.up.right")
        print("PASS: navigation, all districts, edge roads and off-road pin snapping")
    }
}
