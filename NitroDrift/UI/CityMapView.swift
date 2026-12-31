import SwiftUI

struct CityMapView: View {
    @ObservedObject var session: GameSession
    @State private var placing = false

    private var bearing: Int {
        let degrees = Int((session.playerHeading * 180 / .pi).rounded())
        return (degrees % 360 + 360) % 360
    }
    private var direction: String {
        ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][((bearing + 22) / 45) % 8]
    }
    private var district: String {
        CityDistrict.at(x: session.playerX, z: session.playerZ).rawValue.capitalized
    }
    private var free: Bool { session.mode == .freeRide && session.delivery == nil }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.height, geo.size.width * 0.54)
            let rail = (geo.size.width - side) / 2
            let pad = min(19, rail * 0.08)
            HStack(spacing: 0) {
                information(width: rail - pad * 2)
                    .frame(width: rail - pad * 2, alignment: .leading).padding(.horizontal, pad)
                MiniMapView(session: session, expanded: true)
                    .frame(width: side, height: side)
                    .background(
                        RadialGradient(
                            colors: [NitroTheme.cyan.opacity(0.14), .clear], center: .center, startRadius: 0,
                            endRadius: side * 0.73)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard free else {
                            session.setMapOpen(false)
                            return
                        }
                        let scale = (side - 28) / (2 * CityMapGeometry.extent)
                        let x = (location.x - side / 2) / scale
                        let z = (location.y - side / 2) / scale
                        if let site = CitySite.allCases.first(where: { hypot(x - $0.x, z - $0.z) * scale < 18 }) {
                            session.navigate(to: StreetPoint(site), name: site.name)
                        } else if placing {
                            session.navigate(to: StreetPoint(x, z))
                        } else {
                            session.setMapOpen(false)
                        }
                        placing = false
                    }
                    .accessibilityLabel("City map, \(district), heading \(bearing) degrees")
                destinations(height: geo.size.height)
                    .frame(width: rail - pad * 2).padding(.horizontal, pad)
            }
            .background(NitroTheme.background.opacity(0.94).ignoresSafeArea())
            .accessibilityAction(.escape) { session.setMapOpen(false) }
        }
        .buttonStyle(NitroPressStyle())
    }

    private func information(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("CITY MAP").font(.system(size: width < 145 ? 22 : 28, weight: .black)).italic().fontWidth(.condensed)
            Text(session.mode.rawValue.uppercased()).foregroundStyle(NitroTheme.cyan).tracking(1.3)
            if session.mode == .freeRide {
                Button { session.openDispatch() } label: {
                    Label("Dispatch", systemImage: "shippingbox.fill")
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(NitroTheme.lime.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }.foregroundStyle(NitroTheme.lime)
            }
            Spacer(minLength: 7)
            if let route = session.route {
                Text(route.name).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(
                    NitroTheme.orange)
                Label("\(route.meters) m", systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill")
                if free {
                    Button {
                        session.navigate(to: nil)
                        placing = false
                    } label: {
                        Label("Clear route", systemImage: "xmark").frame(height: 33)
                    }.foregroundStyle(.white.opacity(0.8))
                }
            }
            if free {
                Button {
                    placing.toggle()
                } label: {
                    Label(placing ? "Tap a road" : "Drop pin", systemImage: "mappin.and.ellipse")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 41)
                        .foregroundStyle(placing ? NitroTheme.background : NitroTheme.cyan)
                        .background(
                            placing ? NitroTheme.cyan : NitroTheme.cyan.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 11))
                }
            } else if session.mode == .online {
                Label("Rival", systemImage: "circle.fill").foregroundStyle(.red)
            }
            Spacer(minLength: 6)
            Label("YOU", systemImage: "location.north.fill").foregroundStyle(NitroTheme.cyan)
            Text(district).font(.system(size: 19, weight: .bold, design: .rounded))
            Text(direction + String(format: "  %03d°", bearing)).foregroundStyle(.white.opacity(0.75))
        }.lineLimit(1).minimumScaleFactor(0.65)
            .font(.system(size: 12, weight: .bold, design: .monospaced)).padding(.vertical, 15)
    }

    private func destinations(height: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack {
                Spacer()
                Label("N", systemImage: "location.north.fill").font(.caption.bold())
                Button {
                    session.setMapOpen(false)
                } label: {
                    Image(systemName: "xmark").font(.headline.bold()).frame(width: 44, height: 44)
                        .background(.white.opacity(0.12), in: Circle())
                }.accessibilityLabel("Close map")
            }
            Spacer(minLength: 1)
            if free {
                Text("EXPLORE  \(session.discovered.count)/5")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundStyle(NitroTheme.cyan).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(CitySite.allCases) { site in
                    let selected = session.pin == StreetPoint(site)
                    Button {
                        session.navigate(to: StreetPoint(site), name: site.name)
                        placing = false
                    } label: {
                        HStack(spacing: 7) {
                            Image(
                                systemName: session.discovered.contains(site.id)
                                    ? "checkmark.circle.fill" : "\(site.id+1).circle.fill"
                            )
                            .foregroundStyle(selected ? NitroTheme.background : NitroTheme.cyan)
                            Text(site.name).fontWeight(.bold)
                            Spacer(minLength: 0)
                        }
                        .lineLimit(1).minimumScaleFactor(0.75).font(.system(size: 14, design: .rounded))
                        .padding(.horizontal, 8).frame(height: min(44, max(29, (height - 133) / 5)))
                        .foregroundStyle(selected ? NitroTheme.background : .white)
                        .background(
                            selected ? NitroTheme.orange : .white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9)
                        )
                    }
                }
                Text("First visit +250 CR\nAll five +1,000 CR")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 3)
            } else if let race = session.courseRace {
                VStack(alignment: .leading, spacing: 9) {
                    if let gp = session.cupRace {
                        Text(gp.title).foregroundStyle(NitroTheme.gold)
                        ForEach(gp.order.indices, id: \.self) { place in
                            let id = gp.order[place]
                            HStack(spacing: 6) {
                                Text("\(place + 1)").foregroundStyle(.white.opacity(0.7))
                                Circle().fill(GPGrid.color(id)).frame(width: 9, height: 9)
                                Text(GPGrid.names[id])
                                Spacer(minLength: 0)
                                let passed = id == 0 ? race.splits.count : gp.drivers[id - 1].passed
                                Text(passed == race.course.count ? "FIN" : "\(passed)/\(race.course.count)")
                            }
                        }
                    } else {
                        Text(race.course.label).font(.headline).foregroundStyle(NitroTheme.lilac)
                    }
                    Text(race.progress)
                    Text(String(format: "%.1f s left", session.sprintTime)).foregroundStyle(NitroTheme.orange)
                    if let best = race.prior { Text(String(format: "Best %.2f s", best.total)) }
                    if let last = race.splits.last { Text(String(format: "Split %.2f s", last)) }
                    Label("Next gate", systemImage: "circle.fill").foregroundStyle(NitroTheme.orange)
                }.font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
            } else if let run = session.delivery {
                VStack(alignment: .leading, spacing: 10) {
                    Text(run.job.name).font(.headline).foregroundStyle(NitroTheme.lime)
                    ForEach(run.job.stops.indices, id: \.self) { i in
                        Label(run.job.stops[i].name, systemImage: i < run.index ? "checkmark.circle.fill" : "circle.fill")
                            .foregroundStyle(i == run.index ? .white : .white.opacity(0.55))
                    }
                    Text(run.pickup ? "Drive to pickup" : "\(run.secondsLeft(session.raceElapsed)) s left")
                        .foregroundStyle(NitroTheme.orange)
                }.font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Tap map to return").font(.caption)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 9)
    }
}
