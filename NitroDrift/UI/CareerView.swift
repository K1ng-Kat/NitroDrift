import SwiftUI

struct CareerView: View {
    @ObservedObject var session: GameSession
    let back: () -> Void
    @State private var selected: Career.Period? = .day
    @State private var refreshDate = Date()
    @Environment(\.scenePhase) private var scenePhase
    private let career = Career.shared

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 675 || geo.size.height < 350
            let height = max(210, geo.size.height - 78)
            VStack(spacing: 10) {
                header
                HStack(alignment: .top, spacing: compact ? 8 : 14) {
                    streakPanel(compact: compact, height: height)
                        .frame(width: min(270, max(154, geo.size.width * 0.275)))
                    VStack(spacing: 8) {
                        tabs
                        if let period = selected {
                            goals(period, compact: compact, height: height - 52)
                        } else {
                            stats(compact: compact)
                        }
                    }
                }
            }
            .padding(.horizontal, compact ? 10 : 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NitroTheme.background.opacity(0.89).ignoresSafeArea())
        }
        .task {
            while !Task.isCancelled {
                updateDay()
                do { try await Task.sleep(for: .seconds(15)) } catch { break }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { updateDay() }
        }
    }

    private func updateDay() {
        career.refresh()
        refreshDate = Date()
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(NitroPressStyle())
            .accessibilityLabel("Back to main menu")
            Text("CAREER")
                .font(.system(size: 24, weight: .black, design: .rounded)).italic()
            Spacer()
            Text("LVL \(session.level)").foregroundStyle(NitroTheme.cyan)
            Text("\(session.reputation) REP").foregroundStyle(.white.opacity(0.72))
            HStack(spacing: 6) {
                Image(systemName: "dollarsign.circle.fill").foregroundStyle(NitroTheme.orange)
                Text("\(session.cash) CR")
            }
            .padding(.horizontal, 12).frame(height: 32)
            .background(.white.opacity(0.08), in: Capsule())
        }
        .font(.system(size: 13, weight: .heavy, design: .monospaced))
        .minimumScaleFactor(0.72).lineLimit(1)
    }

    private var tabs: some View {
        HStack(spacing: 3) {
            ForEach(Career.Period.allCases) { period in
                tab(period.rawValue, period, ready: career.challenges(period).contains(where: \.ready))
            }
            tab("Stats", nil, ready: false)
        }
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
    }

    private func tab(_ title: String, _ period: Career.Period?, ready: Bool) -> some View {
        Button { selected = period } label: {
            HStack(spacing: 4) {
                Text(title.uppercased())
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.75).lineLimit(1)
                if ready { Circle().fill(NitroTheme.orange).frame(width: 6, height: 6) }
            }
            .frame(maxWidth: .infinity).frame(height: 44)
            .foregroundStyle(selected == period ? NitroTheme.background : .white.opacity(0.82))
            .background(selected == period ? NitroTheme.cyan : .clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(NitroPressStyle())
        .accessibilityAddTraits(selected == period ? .isSelected : [])
    }

    private func streakPanel(compact: Bool, height: CGFloat) -> some View {
        let bonus = career.streakBonus
        let diameter = min(156, max(55, height - (compact ? 149 : 185)))
        return VStack(spacing: compact ? 5 : 8) {
            Text("DRIVING STREAK")
                .tracking(1.2)
                .foregroundStyle(NitroTheme.orange)
            Spacer(minLength: 0)
            ZStack {
                let ring = Circle().trim(from: 0, to: 0.8)
                ring.stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(126))
                Circle().trim(from: 0, to: 0.8 * bonus.progress)
                    .stroke(NitroTheme.orange, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(126))
                VStack(spacing: 0) {
                    Text("\(career.streak)").italic()
                        .font(.system(size: diameter * 0.34, weight: .black, design: .rounded))
                    Text(career.streak == 1 ? "DAY" : "DAYS").foregroundStyle(.white.opacity(0.7))
                }
                Image(systemName: "flame.fill")
                    .font(.system(size: diameter * 0.18))
                    .foregroundStyle(NitroTheme.orange).offset(y: diameter * 0.44)
            }
            .frame(width: diameter, height: diameter)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Text("\(min(bonus.amount, bonus.target)) / \(bonus.target) M TODAY")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
            Text("Drive 500 m each day. Earn up to 400 CR daily.")
                .font(.system(size: compact ? 10 : 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.78)
            rewardButton(bonus, expanded: true)
        }
        .font(.system(size: compact ? 10 : 12, weight: .black, design: .rounded))
        .padding(compact ? 9 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [NitroTheme.orange.opacity(0.18), NitroTheme.panel.opacity(0.9)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(NitroTheme.orange.opacity(0.35)) }
    }

    private func goals(_ period: Career.Period, compact: Bool, height: CGFloat) -> some View {
        let rows = career.challenges(period)
        let rowHeight = max(64, min(120, (height - 39) / 3))
        return VStack(spacing: 7) {
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(rows) { goal in
                        goalRow(goal, compact: compact).frame(height: rowHeight)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(period)
            HStack(spacing: 6) {
                Text(footer(period))
                Spacer(minLength: 0)
                Text("\(rows.filter { $0.claimed }.count)/\(rows.count) CLAIMED")
                    .foregroundStyle(NitroTheme.cyan)
            }
            .font(.system(size: compact ? 10 : 11, weight: .bold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.72)
            .foregroundStyle(.white.opacity(0.75))
        }
    }

    private func footer(_ period: Career.Period) -> String {
        guard period != .lifetime else { return "Lifetime milestones • Scroll for more" }
        let calendar = Calendar(identifier: .gregorian)
        let days = period == .day ? 1 : 7 - (calendar.component(.weekday, from: refreshDate) + 5) % 7
        let midnight = calendar.startOfDay(for: refreshDate)
        let next = calendar.date(byAdding: .day, value: days, to: midnight) ?? midnight
        let minutes = max(1, Int(ceil(next.timeIntervalSince(refreshDate) / 60)))
        let prefix = minutes >= 1440 ? "\(minutes / 1440)d " : ""
        return "Resets in \(prefix)\(minutes / 60 % 24)h \(minutes % 60)m"
    }

    private func goalRow(_ goal: Career.Challenge, compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 12) {
            Image(systemName: goal.claimed ? "checkmark.seal.fill" : goal.metric.icon)
                .font(.system(size: compact ? 17 : 20, weight: .bold))
                .foregroundStyle(NitroTheme.cyan)
                .frame(width: compact ? 28 : 40, height: compact ? 34 : 40)
                .background(NitroTheme.cyan.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(goal.title).font(.system(size: compact ? 14 : 16, weight: .heavy, design: .rounded))
                    Spacer(minLength: 0)
                    Text("\(min(goal.target, goal.amount))/\(goal.target)")
                        .font(.system(size: compact ? 9 : 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                }
                Text(goal.metric.objective(goal.target))
                    .font(.system(size: compact ? 11 : 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.76))
                ProgressView(value: goal.progress).tint(NitroTheme.cyan)
            }
            .lineLimit(1).minimumScaleFactor(0.72)
            rewardButton(goal, expanded: false).frame(width: compact ? 76 : 98)
        }
        .padding(.horizontal, compact ? 8 : 12).frame(maxHeight: .infinity)
        .background(NitroTheme.panel.opacity(0.86), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(goal.ready ? NitroTheme.cyan.opacity(0.8) : .white.opacity(0.12))
        }
    }

    private func rewardButton(_ goal: Career.Challenge, expanded: Bool) -> some View {
        Button {
            let payout = career.claim(goal.id)
            if payout > 0 {
                session.earn(payout)
                session.feedback(.medium)
            }
            updateDay()
        } label: {
            VStack(spacing: 2) {
                if goal.ready {
                    Text("CLAIM").font(.system(size: 10, weight: .heavy, design: .rounded)).tracking(1)
                }
                Text(goal.claimed ? "CLAIMED" : "\(goal.reward.formatted()) CR")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.75).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 44)
            .foregroundStyle(goal.ready ? NitroTheme.background : goal.claimed ? .white.opacity(0.63) : NitroTheme.orange)
            .background(goal.ready ? (expanded ? NitroTheme.orange : NitroTheme.cyan) : .white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(NitroPressStyle())
        .disabled(!goal.ready)
        .accessibilityLabel(goal.claimed ? "Claimed \(goal.title)" : "Claim \(goal.reward) credits for \(goal.title)")
    }

    private func stats(compact: Bool) -> some View {
        let stats = career.lifetime
        let store = UserDefaults.standard
        let items = [
            ("Distance", String(format: "%.2f km", stats.meters / 1000)),
            ("Top speed", "\(stats.topSpeed) km/h"),
            ("Drift points", stats.drift.formatted()),
            ("On nitro", String(format: "%.2f km", stats.nitroMeters / 1000)),
            ("In rain", String(format: "%.2f km", stats.rainMeters / 1000)),
            ("At night", String(format: "%.2f km", stats.nightMeters / 1000)),
            ("Event wins", "\(stats.wins)"),
            ("Levels cleared", "\(session.bestTimes.count)/\(StreetLevel.all.count)"),
            ("Best streak", career.longestStreak == 1 ? "1 day" : "\(career.longestStreak) days"),
            ("Best chain", store.integer(forKey: "skills.best").formatted()),
            ("Chains banked", store.integer(forKey: "skills.count").formatted()),
            ("Skill credits", store.integer(forKey: "skills.credits").formatted() + " CR")
        ]
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                ForEach(items.indices, id: \.self) { i in
                    VStack(spacing: 5) {
                        Text(items[i].0.uppercased())
                            .font(.system(size: compact ? 9 : 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.73))
                        Text(items[i].1)
                            .font(.system(size: compact ? 16 : 19, weight: .black, design: .rounded))
                            .foregroundStyle(NitroTheme.cyan)
                    }
                    .lineLimit(1).minimumScaleFactor(0.70)
                    .frame(maxWidth: .infinity).frame(height: compact ? 54 : 70)
                    .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 13))
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
