import SwiftUI

struct CityMapView: View {
    @ObservedObject var session: GameSession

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

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.height, geo.size.width * 0.59, max(geo.size.width - 302, geo.size.width * 0.52))
            let rail = (geo.size.width - side) / 2
            let pad = min(22, rail * 0.10)
            let compact = rail < 158
            ZStack {
                Color(red: 0.014, green: 0.044, blue: 0.093)
                    .opacity(0.91).ignoresSafeArea()
                MiniMapView(session: session, expanded: true)
                    .frame(width: side, height: side)
                    .background(RadialGradient(colors: [NitroTheme.cyan.opacity(0.12), .clear],
                                               center: .center, startRadius: 0, endRadius: side * 0.73))
                    .accessibilityLabel("City map, \(district), heading \(bearing) degrees")

                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CITY MAP")
                            .font(.system(size: compact ? 22 : 29, weight: .black, design: .rounded))
                            .italic().minimumScaleFactor(0.7)
                        Text(session.mode.rawValue.uppercased())
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .tracking(1.2).foregroundStyle(NitroTheme.cyan)
                        Spacer()
                        Label("YOU", systemImage: "location.north.fill")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .foregroundStyle(NitroTheme.cyan)
                        Text(district)
                            .font(.system(size: compact ? 17 : 21, weight: .bold, design: .rounded))
                            .minimumScaleFactor(0.65)
                        Text(direction + String(format: "  %03d°", bearing))
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.78))
                        if session.mode == .circuit || session.mode == .online {
                            Label("Next gate", systemImage: "circle.fill")
                                .foregroundStyle(.orange).padding(.top, 10)
                            if session.mode == .online {
                                Label("Rival", systemImage: "circle.fill").foregroundStyle(.red)
                            }
                        }
                    }
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .frame(width: rail - 2 * pad, alignment: .leading)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        Button { session.setMapOpen(false) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 18, weight: .bold))
                                .frame(width: 48, height: 48)
                                .background(.white.opacity(0.12), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(NitroPressStyle())
                        .accessibilityLabel("Close map")
                        Spacer()
                        VStack(spacing: 4) {
                            Text("N")
                            Image(systemName: "location.north.fill").font(.system(size: 18))
                            let span = (side - 28) * 150 / 1040
                            Rectangle().frame(width: span, height: 2).padding(.top, 10)
                            Text("150 m")
                        }
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.82))
                    }
                }
                .padding(.horizontal, pad)
                .padding(.vertical, min(24, geo.size.height * 0.055))
            }
            .contentShape(Rectangle())
            .onTapGesture { session.setMapOpen(false) }
            .accessibilityAction(.escape) { session.setMapOpen(false) }
        }
    }
}
