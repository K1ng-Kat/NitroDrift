import SwiftUI

struct StageStars: View {
    let count: Int
    var size: CGFloat = 11
    var body: some View {
        HStack(spacing: size * 0.22) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: "star.fill")
                    .foregroundStyle(i < count ? NitroTheme.gold : .white.opacity(0.19))
            }
        }.font(.system(size: size, weight: .bold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) of 3 stars")
    }
}

struct FinishView: View {
    @ObservedObject var session: GameSession
    let result: RaceResult

    private var next: Bool {
        session.mode == .series && result.won && session.currentLevel.id < StreetLevel.all.count
    }
    private var record: Bool {
        result.won && session.raceElapsed < (session.previousBest ?? .infinity)
            && (session.mode == .series || session.mode == .lab || DriveMode.events.contains(session.mode))
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 350
            HStack(spacing: compact ? 14 : 26) {
                VStack(alignment: .leading, spacing: compact ? 8 : 13) {
                    HStack {
                        Label(session.mode.rawValue.uppercased(), systemImage: "flag.checkered")
                        Spacer(minLength: 0)
                        if record {
                            Text("NEW BEST").foregroundStyle(NitroTheme.lime)
                        }
                    }
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.76))
                    Text(result.title)
                        .font(.system(size: compact ? 32 : 40, weight: .black)).italic().fontWidth(.condensed)
                        .foregroundStyle(result.won ? Color.white : NitroTheme.orange)
                    if session.mode == .series {
                        let level = session.currentLevel
                        let stars = level.stars(result.won ? session.raceElapsed : nil)
                        HStack {
                            StageStars(count: stars, size: compact ? 18 : 24)
                            Spacer()
                            if stars < 3 {
                                let next = level.nextTarget(result.won ? session.raceElapsed : nil)
                                Text("\(next.stars)★  ≤ \(next.seconds)s")
                            } else {
                                Text("GOLD")
                            }
                        }.font(.system(size: 14, weight: .black, design: .monospaced)).foregroundStyle(
                            NitroTheme.gold)
                    }
                    if let run = session.courseRace {
                        HStack {
                            Text(run.course.label)
                            Spacer()
                            if run.bonus > 0 { Text("BONUS +\(run.bonus) CR").foregroundStyle(NitroTheme.gold) }
                            else if let old = run.prior, result.won {
                                Text(String(format: "%+.2f s", session.raceElapsed - old.total))
                                    .foregroundStyle(record ? NitroTheme.lime : NitroTheme.orange)
                            }
                        }.font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(NitroTheme.lilac)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(format: "%.2f s", session.raceElapsed))
                            .font(.system(size: compact ? 24 : 29, weight: .black, design: .rounded))
                            .monospacedDigit()
                        Spacer()
                        if let prior = session.previousBest {
                            Text(String(format: "PB %.2f s", min(prior, result.won ? session.raceElapsed : prior)))
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    Divider().overlay(.white.opacity(0.2))
                    HStack {
                        Text(session.eventSummary(result))
                        Spacer()
                        Text("+\(result.reward.formatted()) CR").foregroundStyle(NitroTheme.gold)
                    }.foregroundStyle(NitroTheme.cyan).font(.system(size: 14, weight: .black, design: .monospaced))
                }
                VStack(spacing: compact ? 7 : 10) {
                    if next {
                        NitroButton(title: "Next level", symbol: "arrow.right", highlighted: true, minimumHeight: 46)
                        {
                            session.startLevel(StreetLevel.all[session.currentLevel.id])
                        }
                    }
                    NitroButton(title: "Race again", symbol: "arrow.clockwise", highlighted: !next, minimumHeight: 46)
                    {
                        if session.mode == .online {
                            session.goToMenu()
                            session.phase = .leaderboard
                        } else {
                            session.start(session.mode)
                        }
                    }
                    if session.mode == .series {
                        NitroButton(title: "Stages", symbol: "flag.checkered", minimumHeight: 46) {
                            session.goToMenu()
                            session.phase = .levels
                        }
                    }
                    if session.mode == .lab {
                        NitroButton(title: "Route Lab", symbol: "map.fill", minimumHeight: 46) {
                            session.goToMenu()
                            session.phase = .lab
                        }
                    }
                    NitroButton(title: "Main menu", symbol: "house.fill", minimumHeight: 46) { session.goToMenu() }
                }.frame(width: min(215, geo.size.width * 0.36))
            }
            .lineLimit(1).minimumScaleFactor(0.66)
            .padding(compact ? 16 : 24)
            .frame(maxWidth: min(610, geo.size.width - 24))
            .background(
                LinearGradient(
                    colors: [Color(red: 0.075, green: 0.13, blue: 0.2), NitroTheme.background],
                    startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 24)
            )
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.14)) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
