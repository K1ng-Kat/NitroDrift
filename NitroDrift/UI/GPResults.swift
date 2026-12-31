import SwiftUI

struct GPStartLights: View {
    let number: Int
    let name: String

    var body: some View {
        let color = number == -1 ? NitroTheme.lime : Color(red: 1, green: 0.19, blue: 0.25)
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(1...3, id: \.self) { i in
                        let on = i <= 4 - number
                        Circle().fill(on ? color : .white.opacity(0.15))
                            .frame(width: 16, height: 16)
                            .overlay { Circle().strokeBorder(.white.opacity(0.3)) }
                            .shadow(color: on ? color.opacity(0.85) : .clear, radius: 6)
                    }
                }
                Text(number == -1 ? "GO!" : name.uppercased())
                    .foregroundStyle(number == -1 ? NitroTheme.lime : .white)
                    .font(.system(size: 17, weight: .black)).italic().fontWidth(.condensed)
            }.padding(.horizontal, 15).frame(height: 39)
                .background(.black.opacity(0.84), in: Capsule())
                .overlay { Capsule().strokeBorder(color.opacity(0.6)) }
            if number > 0 {
                HStack(spacing: 12) {
                    ForEach(1...3, id: \.self) { i in
                        HStack(spacing: 4) {
                            Circle().fill(GPGrid.color(i)).frame(width: 7, height: 7)
                            Text(GPGrid.names[i]).font(.system(size: 11, weight: .heavy, design: .rounded))
                        }
                    }
                }
                .padding(.horizontal, 10).frame(height: 22)
                .background(.black.opacity(0.78), in: Capsule())
            }
        }
            .accessibilityLabel(number == -1 ? "Go" : "\(number) seconds")
    }
}

struct GPStandings: View {
    let times: [Double]
    let board: GPTable?
    let tight: Bool

    var body: some View {
        let finish = GPGrid.order(times)
        let order = board?.order ?? finish
        let totals = board?.scores ?? []
        VStack(spacing: tight ? 3 : 5) {
            HStack(spacing: 6) {
                Text(board == nil ? "FINISH" : "OVERALL")
                Spacer()
                Text("RACE TIME").frame(width: tight ? 66 : 86, alignment: .trailing)
                if board != nil {
                    Text("GAIN").frame(width: 40, alignment: .trailing)
                    Text("PTS").frame(width: 38, alignment: .trailing)
                }
            }.font(.system(size: 11, weight: .heavy, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65)).padding(.horizontal, 10)
            ForEach(0..<4, id: \.self) { rank in
                let id = order[rank]
                HStack(spacing: 6) {
                    Text("\(rank + 1)").frame(width: 15)
                    Circle().fill(GPGrid.color(id)).frame(width: 9, height: 9)
                    Text(GPGrid.names[id]).fontWeight(.black)
                    Spacer(minLength: 1)
                    Text(String(format: "%.2f s", times[id])).frame(width: tight ? 66 : 86, alignment: .trailing)
                    if board != nil {
                        let place = finish.firstIndex(of: id)!
                        Text("+\(GPGrid.points[place])").foregroundStyle(.white.opacity(0.7))
                            .frame(width: 40, alignment: .trailing)
                        Text("\(totals[id])").foregroundStyle(NitroTheme.gold)
                            .frame(width: 38, alignment: .trailing)
                    }
                }
                .font(.system(size: tight ? 13 : 16, weight: .bold, design: .rounded)).monospacedDigit()
                .padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(id == 0 ? NitroTheme.cyan.opacity(0.2) : Color.white.opacity(0.075),
                            in: RoundedRectangle(cornerRadius: 9))
            }
        }.lineLimit(1).minimumScaleFactor(0.6)
    }
}

struct GPFinishView: View {
    @ObservedObject var session: GameSession
    let race: GPRace
    let result: RaceResult

    private var place: Int {
        if race.final, let board = race.board { return board.order.firstIndex(of: 0)! + 1 }
        return session.racePosition
    }
    private var tint: Color { race.times.isEmpty ? NitroTheme.orange : place == 1 ? NitroTheme.gold : NitroTheme.cyan }
    private var next: String {
        if race.times.isEmpty { return "Retry race" }
        if race.entry == nil { return "Rematch" }
        return race.final ? "View cups" : "Next race"
    }

    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.height < 345 || geo.size.width < 665
            VStack(spacing: tight ? 9 : 14) {
                HStack {
                    Label(race.entry?.cup.title.uppercased() ?? "ROUTE LAB", systemImage: "flag.checkered")
                        .foregroundStyle(tint)
                    Text(" / " + (race.entry == nil ? race.tier.title.uppercased() : race.label))
                    Spacer(minLength: 0)
                    Text(race.title.uppercased()).italic()
                }.font(.system(size: tight ? 15 : 19, weight: .black)).fontWidth(.condensed)
                HStack(spacing: tight ? 12 : 20) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(race.times.isEmpty ? "TIME’S UP" : race.final ? "CUP RESULT" : "RACE RESULT")
                            .font(.system(size: tight ? 14 : 17, weight: .black)).tracking(1.2)
                        Text(race.times.isEmpty ? "DNF" : GPGrid.place(place).uppercased())
                            .font(.system(size: tight ? 62 : 85, weight: .black)).fontWidth(.compressed).italic()
                            .foregroundStyle(tint)
                        Text("+\(result.reward.formatted()) CR").font(.system(size: tight ? 18 : 24, weight: .black, design: .rounded))
                        if let wrap = race.newWrap {
                            Label(wrap + " unlocked", systemImage: "lock.open.fill").foregroundStyle(NitroTheme.lime)
                        } else if race.final && !race.times.isEmpty {
                            Text("Final race · \(GPGrid.place(session.racePosition))")
                        }
                    }.frame(width: min(222, geo.size.width * 0.30), alignment: .leading)
                    if race.times.isEmpty {
                        VStack(alignment: .leading, spacing: 11) {
                            Text(session.courseRace?.progress ?? "").foregroundStyle(tint)
                            Text("Reach each gate before time runs out. Retry this race to keep going.")
                                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    } else {
                        GPStandings(times: race.times, board: race.board, tight: tight)
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        if race.final && !race.times.isEmpty { session.goToMenu() }
                        else { session.leaveGrid() }
                    } label: {
                        Text(race.final && !race.times.isEmpty ? "Menu" : race.entry == nil ? "Route Lab" : "Cups")
                            .padding(.horizontal, 18).frame(height: 46)
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                    }
                    if race.newWrap != nil {
                        Button {
                            session.goToMenu()
                            GarageStyle.shared.tab = .wraps
                            session.phase = .garage
                        } label: {
                            Label("Garage", systemImage: "car.fill").padding(.horizontal, 14).frame(height: 46)
                                .foregroundStyle(NitroTheme.lime)
                                .background(NitroTheme.lime.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                        }
                    }
                    Spacer(minLength: 2)
                    Button {
                        if let entry = race.entry, !race.times.isEmpty {
                            if race.final { session.leaveGrid() }
                            else { session.beginCup(entry) }
                        } else { session.start(.cup) }
                    } label: {
                        HStack {
                            Text(next.uppercased()).font(.system(size: 17, weight: .black)).italic()
                            Image(systemName: "arrow.right")
                        }.frame(minWidth: tight ? 151 : 192, minHeight: 46)
                            .foregroundStyle(NitroTheme.background)
                            .background(tint, in: RoundedRectangle(cornerRadius: 11))
                    }
                }
            }
            .font(.system(size: tight ? 13 : 15, weight: .heavy, design: .rounded))
            .buttonStyle(NitroPressStyle())
            .lineLimit(1).minimumScaleFactor(0.65)
            .padding(tight ? 16 : 23)
            .background(NitroTheme.panel.opacity(0.95), in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(tint.opacity(0.52)) }
            .padding(tight ? 9 : 18)
            .frame(maxWidth: 800, maxHeight: 420)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
