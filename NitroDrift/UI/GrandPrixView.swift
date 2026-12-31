import SwiftUI

extension GPCup {
    var color: Color { [NitroTheme.cyan, NitroTheme.lime, NitroTheme.gold][rawValue] }
}

extension GPGrid {
    static func color(_ id: Int) -> Color {
        if id == 0 { return NitroTheme.cyan }
        return Color(uiColor: [CarPaint.magenta, .sunburst, .venom][id - 1].color)
    }
}

private struct GPBackdrop: View {
    let tint: Color
    var body: some View {
        LinearGradient(colors: [NitroTheme.background, NitroTheme.panel.opacity(0.96),
                                NitroTheme.background.opacity(0.92)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                LinearGradient(colors: [tint.opacity(0.12), .clear, .clear],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
            .ignoresSafeArea()
    }
}

struct GrandPrixView: View {
    @ObservedObject var session: GameSession
    @State private var clearing = false
    @State private var showScores = false
    private var entry: GPEntry { session.cupBook.selection }
    private var cup: GPCup { entry.cup }
    private var table: GPTable { session.cupBook.table(entry) }
    private var round: Int { table.rounds.count }
    private var complete: Bool { round == cup.stages.count }

    private func select(_ next: GPEntry) {
        session.cupBook.choose(next)
        showScores = false
        session.feedback(.light)
    }

    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.height < 345 || geo.size.width < 665
            VStack(spacing: tight ? 7 : 12) {
                header(tight)
                HStack(spacing: tight ? 10 : 18) {
                    VStack(spacing: tight ? 6 : 9) {
                        ForEach(GPCup.allCases, id: \.rawValue) { series in
                            card(series, tight)
                        }
                    }.frame(width: min(276, geo.size.width * 0.32))
                    schedule(tight)
                }
            }
            .padding(.horizontal, tight ? 10 : 20).padding(.vertical, tight ? 6 : 13)
            .frame(maxWidth: 1020, maxHeight: 510)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(NitroPressStyle())
        .font(.system(size: 13, weight: .bold, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.65)
        .background(GPBackdrop(tint: cup.color))
        .alert("Restart \(cup.title)?", isPresented: $clearing) {
            Button("Restart", role: .destructive) {
                session.cupBook.restart(entry)
                showScores = false
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clear only the \(entry.tier.title) standings for this cup. Your trophies, credits and wraps stay unlocked.")
        }
    }

    private func header(_ tight: Bool) -> some View {
        HStack(spacing: tight ? 8 : 13) {
            Button { session.phase = .menu } label: {
                Image(systemName: "chevron.left").frame(width: 42, height: 42)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }.accessibilityLabel("Main menu")
            Text("GRAND PRIX").font(.system(size: tight ? 25 : 32, weight: .black)).fontWidth(.condensed).italic()
            Label("\(session.cupBook.trophies)/9", systemImage: "trophy.fill").foregroundStyle(NitroTheme.gold)
            Spacer(minLength: 0)
            HStack(spacing: 1) {
                ForEach(GPClass.allCases, id: \.rawValue) { tier in
                    let active = entry.tier == tier
                    Button { select(GPEntry(cup: cup, tier: tier)) } label: {
                        Text(tier.title.uppercased()).fontWeight(.black)
                            .frame(width: tight ? 59 : 74, height: 36)
                            .foregroundStyle(active ? NitroTheme.background : .white)
                            .background(active ? cup.color : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                    }.accessibilityAddTraits(active ? .isSelected : [])
                }
            }.padding(3).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
        }
    }

    private func card(_ series: GPCup, _ tight: Bool) -> some View {
        let active = series == cup
        let choice = GPEntry(cup: series, tier: entry.tier)
        let cleared = session.cupBook.table(choice).rounds.count
        let color = series.color
        return Button { select(choice) } label: {
            HStack(spacing: tight ? 8 : 13) {
                Image(systemName: series.emblem)
                    .font(.system(size: tight ? 23 : 31, weight: .black)).foregroundStyle(color)
                    .frame(width: tight ? 31 : 43)
                    .shadow(color: color.opacity(0.4), radius: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text(series.title.uppercased())
                        .font(.system(size: tight ? 20 : 25, weight: .black)).italic().fontWidth(.condensed)
                    HStack(spacing: 6) {
                        Text("\(cleared)/\(series.stages.count) RACES")
                        if let rank = session.cupBook.best(choice) {
                            Text(GPGrid.place(rank).uppercased()).foregroundStyle(rank == 1 ? NitroTheme.gold : color)
                        }
                    }.font(.system(size: tight ? 10 : 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
                Image(systemName: active ? "chevron.right.2" : "chevron.right").foregroundStyle(color)
            }
            .padding(.horizontal, tight ? 10 : 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                LinearGradient(colors: [color.opacity(active ? 0.32 : 0.11), .white.opacity(0.04)],
                               startPoint: .leading, endPoint: .trailing)
                    .overlay(alignment: .trailing) {
                        HStack(spacing: 6) {
                            ForEach(0..<3, id: \.self) { _ in
                                Rectangle().fill(color.opacity(active ? 0.11 : 0.04)).frame(width: 11)
                            }
                        }.scaleEffect(y: 1.5).rotationEffect(.degrees(24)).offset(x: -12)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(active ? color : .white.opacity(0.13), lineWidth: 1.5) }
        }.accessibilityAddTraits(active ? .isSelected : [])
    }

    private func schedule(_ tight: Bool) -> some View {
        let next = cup.stages[complete ? 0 : round]
        return VStack(alignment: .leading, spacing: tight ? 5 : 8) {
            HStack(spacing: 8) {
                Text(showScores ? "STANDINGS" : complete ? "CUP COMPLETE" : "ROUND \(round + 1) OF \(cup.stages.count)")
                    .font(.system(size: tight ? 13 : 16, weight: .black)).tracking(1).foregroundStyle(cup.color)
                Spacer(minLength: 0)
                if round > 0 {
                    Button { showScores.toggle() } label: {
                        Label(showScores ? "Rounds" : "Standings", systemImage: showScores ? "flag.checkered" : "list.number")
                            .frame(height: 32)
                    }
                    if !complete {
                        Button { clearing = true } label: {
                            Image(systemName: "arrow.counterclockwise").frame(width: 34, height: 32)
                        }.accessibilityLabel("Reset this cup")
                    }
                } else {
                    Text("10 / 6 / 4 / 2 PTS").monospacedDigit().foregroundStyle(.white.opacity(0.7))
                }
            }.frame(height: tight ? 26 : 32)
            if showScores && round > 0 {
                GPStandings(times: table.rounds[round - 1], board: table, tight: tight)
            } else {
                HStack(spacing: tight ? 9 : 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(cup.stages.indices, id: \.self) { i in
                            stageRow(i, tight)
                        }
                    }
                    GPTrace(course: next.course, tint: cup.color)
                        .frame(maxWidth: tight ? 98 : 144)
                }.frame(maxHeight: .infinity)
            }
            HStack(spacing: 9) {
                Label("\(entry.purse.formatted()) CR", systemImage: "trophy.fill").foregroundStyle(NitroTheme.gold)
                Label(GarageLook.Wrap.prize(cup).title + " wrap",
                      systemImage: session.cupBook.gold(cup) ? "checkmark.circle.fill" : "lock.fill")
                Spacer(minLength: 0)
                Text("3 rivals · No contact").foregroundStyle(.white.opacity(0.68))
            }.font(.system(size: tight ? 11 : 13, weight: .bold, design: .rounded))
            Button {
                if complete { session.cupBook.restart(entry) }
                session.beginCup(entry)
            } label: {
                HStack {
                    Text(complete ? "RACE AGAIN" : round > 0 ? "RESUME" : "START CUP")
                        .font(.system(size: tight ? 17 : 20, weight: .black)).italic().fontWidth(.condensed)
                    Spacer(minLength: 4)
                    Text(next.title)
                    Image(systemName: "arrow.right").fontWeight(.black)
                }.padding(.horizontal, 15).frame(height: tight ? 42 : 49)
                    .foregroundStyle(NitroTheme.background)
                    .background(cup.color, in: RoundedRectangle(cornerRadius: 12))
            }
        }.padding(tight ? 9 : 14)
            .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.14)) }
    }

    private func stageRow(_ i: Int, _ tight: Bool) -> some View {
        let stage = cup.stages[i]
        return HStack(spacing: 7) {
            Text(String(format: "%02d", i + 1)).font(.system(size: 12, weight: .black, design: .monospaced))
                .foregroundStyle(cup.color)
            Text(stage.title).font(.system(size: tight ? 14 : 16, weight: .heavy, design: .rounded))
            Spacer(minLength: 0)
            if i < round {
                let place = GPGrid.order(table.rounds[i]).firstIndex(of: 0)! + 1
                Text(GPGrid.place(place)).foregroundStyle(place == 1 ? NitroTheme.gold : .white)
            } else {
                Text("\(stage.course.meters) m").font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }.padding(.horizontal, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(i == round ? cup.color.opacity(0.17) : Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
    }
}

/// Fit the actual route, including open sprints, into a north-up preview.
private struct GPTrace: View {
    let course: CustomCourse
    let tint: Color

    var body: some View {
        Canvas { ctx, size in
            let points = ([CustomCourse.start] + course.gates).map(CustomCourse.point)
            let minX = points.map(\.x).min()!, minZ = points.map(\.z).min()!
            let w = points.map(\.x).max()! - minX, h = points.map(\.z).max()! - minZ
            let scale = max(0, min((size.width - 30) / max(1, w), (size.height - 30) / max(1, h)))
            var grid = Path()
            for i in stride(from: 0.0, to: max(size.width, size.height), by: 15.0) {
                grid.move(to: CGPoint(x: i, y: 0))
                grid.addLine(to: CGPoint(x: i, y: size.height))
                grid.move(to: CGPoint(x: 0, y: i))
                grid.addLine(to: CGPoint(x: size.width, y: i))
            }
            ctx.stroke(grid, with: .color(.white.opacity(0.085)), lineWidth: 1)
            let path = points.map { p in
                CGPoint(x: size.width / 2 + (p.x - minX - w / 2) * scale,
                        y: size.height / 2 + (p.z - minZ - h / 2) * scale)
            }
            var line = Path()
            line.addLines(path)
            ctx.stroke(line, with: .color(tint.opacity(0.25)), style: StrokeStyle(lineWidth: 10, lineJoin: .round))
            ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
            for (i, p) in path.enumerated() {
                let r: CGFloat = i == 0 || i == path.count - 1 ? 5 : 3
                let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                ctx.fill(dot, with: .color(i == path.count - 1 ? NitroTheme.gold : .white))
            }
        }
        .background(tint.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel("Next race, \(course.count) gates, \(course.laps) laps")
    }
}
