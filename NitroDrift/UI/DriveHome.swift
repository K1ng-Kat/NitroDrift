import SwiftUI

struct DriveHome: View {
    @ObservedObject var session: GameSession
    let navigate: (GamePhase) -> Void
    @State private var rewards = Career.shared.readyCount
    private let accent = NitroTheme.cyan

    var body: some View {
        GeometryReader { geo in
            let h = min(500, geo.size.height)
            let tight = h < 350
            let w = min(295, geo.size.width * 0.352)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: tight ? 5 : 8) {
                    HStack(spacing: 0) {
                        Text("NITRO")
                        Text("DRIFT").foregroundStyle(accent)
                    }
                    .font(.system(size: 54, weight: .black, design: .default))
                    .fontWidth(.compressed).italic().tracking(-1.8)
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                    .frame(height: tight ? 44 : 61)
                    HStack(spacing: 6) {
                        Image(systemName: "car.side.fill").foregroundStyle(accent)
                        Text(session.carStyle.title.uppercased()).fontWeight(.bold)
                        Text(" / " + session.paint.title.uppercased()).foregroundStyle(.white.opacity(0.68))
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.bottom, tight ? 3 : 8)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    option("Free Ride", "steeringwheel", hero: true) { session.start(.freeRide) }
                    option("Grand Prix", "trophy.fill", count: "\(session.cupBook.trophies)/9") { navigate(.cup) }
                    option(
                        "Street Series", "flag.checkered",
                        count: "\(session.bestTimes.count)/\(StreetLevel.all.count)"
                    ) { navigate(.levels) }
                    option("Events", "stopwatch.fill", count: "\(DriveMode.events.count) + LAB") { navigate(.events) }
                    option("Garage", "wrench.and.screwdriver.fill") { navigate(.garage) }
                    option("Online", "person.2.fill") { navigate(.leaderboard) }
                }
                .frame(width: w)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 10) {
                    HStack(spacing: 6) {
                        Label("\(session.cash.formatted()) CR", systemImage: "dollarsign.circle.fill")
                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white, NitroTheme.orange)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 13).frame(height: 40)
                            .background(.black.opacity(0.74), in: Capsule())
                        Button {
                            navigate(.settings)
                        } label: {
                            Image(systemName: "gearshape.fill").font(.system(size: 20))
                                .frame(width: 44, height: 44)
                                .background(.black.opacity(0.74), in: Circle())
                        }.buttonStyle(NitroPressStyle()).accessibilityLabel("Settings")
                    }
                    Spacer(minLength: 4)
                    Button {
                        navigate(.dispatch)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "shippingbox.fill")
                            Text("DISPATCH").font(.system(size: 15, weight: .black)).italic()
                            Spacer(minLength: 0)
                            Text("\(session.deliveryRecords.count)/\(DeliveryJob.all.count)")
                                .font(.system(size: 12, weight: .black, design: .monospaced))
                        }
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(NitroTheme.lime)
                        .padding(.horizontal, 14).frame(height: tight ? 40 : 46)
                        .background(NitroTheme.background.opacity(0.93), in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(NitroTheme.lime.opacity(0.68)) }
                    }.buttonStyle(NitroPressStyle())
                    profile
                    Button {
                        session.start(.freeRide)
                        session.setMapOpen(true)
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "map.fill").foregroundStyle(accent)
                            Text("CITY MAP").font(.system(size: 14, weight: .black, design: .rounded))
                            Spacer(minLength: 0)
                            Text("\(session.discovered.count) / 5")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                        }
                        .padding(.horizontal, 14).frame(height: 46)
                        .background(.black.opacity(0.79), in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.2)) }
                    }.buttonStyle(NitroPressStyle())
                }.frame(width: min(214, geo.size.width * 0.32))
            }
            .padding(.vertical, tight ? 7 : 14)
            .padding(.horizontal, geo.size.width < 650 ? 11 : 19)
            .frame(height: h)
            .frame(maxHeight: .infinity)
        }
        .background(
            LinearGradient(
                colors: [.clear, .black.opacity(0.14), .black.opacity(0.45)], startPoint: .center, endPoint: .bottom
            ).ignoresSafeArea()
        )
        .onAppear {
            Career.shared.refresh()
            rewards = Career.shared.readyCount
        }
    }

    private func option(
        _ title: String, _ icon: String, hero: Bool = false, count: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 17, weight: .bold))
                    .frame(width: 20).foregroundStyle(hero ? NitroTheme.background : (icon == "trophy.fill" ? NitroTheme.gold : accent))
                Text(title.uppercased()).font(.system(size: hero ? 19 : 16, weight: .black))
                    .fontWidth(.condensed).italic().tracking(0.6).lineLimit(1).minimumScaleFactor(0.72)
                Spacer(minLength: 0)
                if let count {
                    Text(count).font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.8))
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .black))
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(hero ? NitroTheme.background : Color.white)
            .background(
                LinearGradient(
                    colors: hero
                        ? [Color(red: 0.25, green: 0.94, blue: 1), accent]
                        : [NitroTheme.panel, NitroTheme.background.opacity(0.83)], startPoint: .leading,
                    endPoint: .trailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(hero ? 0.45 : 0.17)) }
            .shadow(color: hero ? accent.opacity(0.27) : .clear, radius: 12)
            .contentShape(Rectangle())
        }.buttonStyle(NitroPressStyle())
    }

    private var profile: some View {
        Button {
            navigate(.career)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("LVL \(session.level)").foregroundStyle(accent)
                        .font(.system(size: 18, weight: .black)).italic()
                    Spacer()
                    Text("\(session.reputation % GameSession.repPerRank) / \(GameSession.repPerRank) REP")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                ProgressView(
                    value: Double(session.reputation % GameSession.repPerRank), total: Double(GameSession.repPerRank)
                ).tint(accent)
                Divider().overlay(.white.opacity(0.2))
                HStack {
                    Image(systemName: "trophy.fill").foregroundStyle(NitroTheme.orange)
                    Text("CAREER").fontWeight(.black)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }.font(.system(size: 15, weight: .heavy, design: .rounded))
                Text(rewards > 0 ? "Claim rewards  •  \(rewards)" : "Challenges & badges")
                    .foregroundStyle(rewards > 0 ? NitroTheme.orange : .white.opacity(0.76))
                    .font(.system(size: 12, weight: .semibold))
            }.lineLimit(1).minimumScaleFactor(0.7)
                .padding(14).background(NitroTheme.background.opacity(0.93), in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.18)) }
        }.buttonStyle(NitroPressStyle())
    }
}

struct StreetEventsView: View {
    @ObservedObject var session: GameSession
    let back: () -> Void
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let tiny = w < 660
            let gap: CGFloat = tiny ? 7 : 10
            VStack(spacing: 9) {
                HStack(spacing: 14) {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.headline.bold())
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }.accessibilityLabel("Back")
                    Text("STREET EVENTS").font(.system(size: 24, weight: .black)).italic()
                    Spacer()
                    Button { session.phase = .lab } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill")
                            Text("ROUTE LAB").italic()
                            if !tiny { Text("•  Build & race").fontWeight(.semibold) }
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .font(.system(size: 14, weight: .black, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 14).frame(height: 42)
                        .background(NitroTheme.lilac, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(NitroTheme.background)
                    }
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: 3), spacing: gap)
                    {
                        ForEach(DriveMode.events, id: \.self) { mode in
                            card(mode, short: tiny, height: max(131, min(191, (geo.size.height - 82) / 2)))
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize)
            }.padding(.horizontal, tiny ? 10 : 20).padding(.vertical, 9)
                .background(NitroTheme.background.opacity(0.76).ignoresSafeArea())
        }.buttonStyle(NitroPressStyle())
    }

    private func card(_ mode: DriveMode, short: Bool, height: CGFloat) -> some View {
        let e = mode.eventDetails
        let color = mode == .pursuit || mode == .driftRush ? NitroTheme.orange : NitroTheme.cyan
        let best = session.eventTimes[mode.rawValue] ?? (mode == .circuit ? session.bestCircuitTime : 0)
        return Button {
            session.start(mode)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: e.icon).font(.system(size: 19, weight: .bold))
                    Spacer()
                    Text("\(e.time) SEC").font(.system(size: 11, weight: .heavy, design: .monospaced))
                }.foregroundStyle(color)
                Text(mode.rawValue.uppercased()).font(.system(size: short ? 17 : 20, weight: .black))
                    .fontWidth(.condensed).italic().lineLimit(1)
                Text(e.instructions).font(.system(size: short ? 11 : 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8)).lineLimit(3).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                HStack {
                    Text("\(e.reward.formatted()) CR").foregroundStyle(color)
                    Spacer(minLength: 3)
                    if best > 0 {
                        if session.ghostEnabled && PersonalGhost.hasRecord(mode) { Image(systemName: "car.2.fill") }
                        Text(String(format: "PB %.1fs", best))
                    }
                    Image(systemName: "play.fill")
                }.font(.system(size: 11, weight: .black, design: .monospaced)).lineLimit(1)
            }
            .minimumScaleFactor(0.76)
            .padding(short ? 10 : 13)
            .frame(maxWidth: .infinity).frame(height: height)
            .background(
                LinearGradient(
                    colors: [color.opacity(0.18), NitroTheme.panel], startPoint: .topLeading,
                    endPoint: .bottomTrailing)
            )
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(color.opacity(0.43)) }
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
}
