import SwiftUI

/// The small map follows the player. The full view keeps north and the whole
/// road network fixed while the player and race markers move over it.
struct MiniMapView: View {
    @ObservedObject var session: GameSession
    var expanded = false

    var body: some View {
        Canvas { context, size in
            let focus = CGPoint(x: session.playerX, y: session.playerZ)
            let map = CityMapGeometry(size: size, focus: expanded ? nil : focus)
            let car = map.point(session.playerX, session.playerZ)
            let end = CityMapGeometry.extent
            var streets = Path()
            for road in CityMapGeometry.roads {
                streets.move(to: map.point(road, -end))
                streets.addLine(to: map.point(road, end))
                streets.move(to: map.point(-end, road))
                streets.addLine(to: map.point(end, road))
            }
            if expanded {
                let origin = map.point(0, 0)
                var blocks = context
                blocks.translateBy(x: origin.x, y: origin.y)
                blocks.scaleBy(x: map.scale, y: map.scale)
                blocks.fill(Self.lots, with: .color(Color(red: 0.11, green: 0.20, blue: 0.30)))
                blocks.fill(Self.roofs, with: .color(Color(red: 0.18, green: 0.29, blue: 0.41)))
                let width = 24 * map.scale
                context.stroke(streets, with: .color(.black.opacity(0.8)), lineWidth: width + 2)
                context.stroke(streets, with: .color(Color(red: 0.46, green: 0.61, blue: 0.74)), lineWidth: width)
                context.stroke(streets, with: .color(.white.opacity(0.55)),
                               style: StrokeStyle(lineWidth: 0.8, dash: [4, 4]))
            } else {
                context.stroke(streets, with: .color(.gray.opacity(0.55)), lineWidth: 4)
            }

            if let race = session.courseRace, expanded {
                CourseGrid.draw(race.course, in: &context, point: { index in
                    let p = CustomCourse.point(index)
                    return map.point(p.x, p.z)
                }, scale: map.scale * 150, editing: false, passed: race.currentIndex)
            }
            let goal = session.destination.map { map.point($0.x,$0.z) }
            let exploring = session.mode == .freeRide && session.delivery == nil && expanded
            if let route = session.route {
                var trace = Path()
                trace.move(to: car)
                for point in route.points { trace.addLine(to: map.point(point.x,point.z)) }
                context.stroke(trace, with: .color(.black.opacity(0.75)),
                               style: StrokeStyle(lineWidth: expanded ? 6 : 4,lineCap: .round,lineJoin:.round))
                context.stroke(trace, with: .color(NitroTheme.orange),
                               style: StrokeStyle(lineWidth: expanded ? 4 : 2.6,lineCap: .round,lineJoin:.round))
            }
            let rival = session.mode == .online ? OnlineRacing.shared.remoteState.map { map.point($0.x, $0.z) } : nil
            if expanded && session.courseRace == nil {
                var markers = [Optional(car), goal, rival].compactMap { $0 }
                if exploring { markers += CitySite.allCases.map { map.point($0.x, $0.z) } }
                drawDistricts(in: &context, map: map, avoiding: markers)
            }

            func circle(_ p: CGPoint, _ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
            }
            if let goal {
                let pin = circle(goal, expanded ? 7 : 4)
                context.fill(pin, with: .color(session.delivery?.pickup == true ? NitroTheme.lime : NitroTheme.orange))
                if expanded { context.stroke(pin, with: .color(.white), lineWidth: 2) }
            }
            if exploring {
                for site in CitySite.allCases {
                    let p = map.point(site.x,site.z)
                    let active = session.pin == StreetPoint(site)
                    let ring = circle(p, expanded ? 10.5 : 5)
                    let tint = active ? NitroTheme.orange : NitroTheme.cyan
                    context.fill(ring, with:.color(active ? tint : NitroTheme.background))
                    context.stroke(ring, with:.color(tint),lineWidth:1.7)
                    let number = session.discovered.contains(site.id) ? "✓" : String(site.id+1)
                    let label = Text(number).font(.system(size:12,weight:.black)).foregroundColor(active ? .black : .white)
                    context.draw(label,at:p)
                }
            }
            if let rival {
                let pin = circle(rival, expanded ? 5 : 3)
                context.fill(pin, with: .color(.red))
                if expanded { context.stroke(pin, with: .color(.white), lineWidth: 1.5) }
            }
            let radius: Double = expanded ? min(16, max(10.5, map.scale * 35)) : 8
            if expanded {
                let ring = circle(car, radius * 1.45)
                context.fill(ring, with: .color(.black.opacity(0.78)))
                context.stroke(ring, with: .color(NitroTheme.cyan.opacity(0.95)), lineWidth: 1.5)
            }
            if let race = session.cupRace {
                let dotSize: Double = expanded ? 4.8 : 3
                let clearance = (expanded ? radius * 1.45 : radius) + dotSize + 2
                var occupied = [CGPoint]()
                for (i, driver) in race.drivers.enumerated() where !driver.finished {
                    let actual = map.point(driver.x, driver.z)
                    let location = CityMapGeometry.rivalPin(actual, car: car, clearance: clearance,
                                                           dot: dotSize, size: size, occupied: occupied)
                    occupied.append(location)
                    let color = GPGrid.color(i + 1)
                    if expanded && actual != location {
                        var line = Path()
                        line.addLines([actual, location])
                        context.stroke(line, with: .color(color.opacity(0.8)), lineWidth: 1.1)
                    }
                    let dot = circle(location, dotSize)
                    context.fill(dot, with: .color(color))
                    context.stroke(dot, with: .color(.black), lineWidth: 1)
                }
            }
            var arrow = Path()
            arrow.addLines(map.arrow(at: car, heading: session.playerHeading, radius: radius))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(NitroTheme.cyan))
            context.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: expanded ? 1.8 : 1, lineJoin: .round))
        }
    }

    // A schematic of the four perimeter rows and four tower footprints per
    // block, built once in metres instead of generating a second 3D city.
    static let lots: Path = {
        var path = Path()
        for x in CityMapGeometry.roads.dropLast() {
            for z in CityMapGeometry.roads.dropLast() {
                path.addRoundedRect(in: CGRect(x: x + 15, y: z + 15, width: 120, height: 120),
                                    cornerSize: CGSize(width: 8, height: 8))
            }
        }
        return path
    }()

    static let roofs: Path = {
        var path = Path()
        for x in CityMapGeometry.roads.dropLast() {
            for z in CityMapGeometry.roads.dropLast() {
                for u in [57.0, 93.0] {
                    for v in [57.0, 93.0] {
                        path.addRect(CGRect(x: x + u - 13, y: z + v - 13, width: 26, height: 26))
                    }
                }
                for i in 0..<5 {
                    let a = 20 + Double(i) * 19
                    path.addRect(CGRect(x: x + a, y: z + 20, width: 16, height: 15))
                    path.addRect(CGRect(x: x + 134 - a, y: z + 115, width: 16, height: 15))
                    path.addRect(CGRect(x: x + 20, y: z + 134 - a, width: 15, height: 16))
                    path.addRect(CGRect(x: x + 115, y: z + a, width: 15, height: 16))
                }
            }
        }
        return path
    }()

    private func drawDistricts(in context: inout GraphicsContext, map: CityMapGeometry, avoiding markers: [CGPoint]) {
        let current = CityDistrict.at(x: session.playerX, z: session.playerZ)
        let fontSize = min(15, max(8, map.scale * 30))
        let offset = session.mode == .freeRide ? 115.0 : 0
        for district in CityDistrict.allCases {
            let location: (Double, Double)
            switch district {
            case .midtown: location = (0, -225 - offset)
            case .downtown: location = (0, 225)
            case .westEnd: location = (-300, -75)
            case .skylineEast: location = (300, -225 - offset)
            case .port: location = (300, 225 + offset)
            }
            let selected = district == current
            let label = context.resolve(Text(district.rawValue)
                .font(.system(size: fontSize, weight: .black, design: .rounded))
                .foregroundColor(selected ? NitroTheme.cyan : .white))
            let size = label.measure(in: CGSize(width: 200, height: 40))
            let p = map.point(location.0, location.1)
            let rect = CGRect(x: p.x - size.width / 2 - 4, y: p.y - size.height / 2 - 2,
                              width: size.width + 8, height: size.height + 4)
            // The current district also appears beside the map. Give moving
            // markers priority whenever a street runs beneath a name.
            let margin = max(14, map.scale * 48)
            guard !markers.contains(where: { rect.insetBy(dx: -margin, dy: -margin).contains($0) }) else { continue }
            context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(.black.opacity(0.82)))
            context.draw(label, at: p)
        }
    }
}
