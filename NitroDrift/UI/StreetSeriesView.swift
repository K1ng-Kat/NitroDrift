import SwiftUI

/// Avoid flashing a loader when the streets are already prepared in the menu.
struct DriveLaunchCover: View {
    @State private var waiting = false

    var body: some View {
        ZStack {
            if waiting {
                NitroTheme.background.opacity(0.9).ignoresSafeArea()
                HStack(spacing: 12) {
                    ProgressView().tint(NitroTheme.cyan)
                    Text("Preparing streets…").font(.system(size: 16, weight: .bold, design: .rounded))
                }
            }
        }
        .task {
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            waiting = true
        }
    }
}

struct DriverProgress: View {
    @ObservedObject var session: GameSession
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 8) {
                HStack {
                    Text("LVL \(session.level)").foregroundStyle(NitroTheme.cyan)
                    Spacer()
                    Text(session.wins == 1 ? "1 WIN" : "\(session.wins) WINS")
                }
                .font(.system(size: 13, weight: .black, design: .rounded))
                let progress = session.reputation % GameSession.repPerRank
                ProgressView(value: Double(progress), total: Double(GameSession.repPerRank))
                    .tint(NitroTheme.cyan)
                Text("\(progress) / \(GameSession.repPerRank) REP")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider().overlay(.white.opacity(0.2))
                HStack {
                    Image(systemName: "flag.checkered")
                    Text("PLAY LEVELS")
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .foregroundStyle(NitroTheme.cyan)
                .font(.system(size: 13, weight: .black, design: .rounded))
            }
            .frame(width: 145)
            .padding(14)
            .background(NitroTheme.panel.opacity(0.92), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.16)) }
        }
        .buttonStyle(NitroPressStyle())
    }
}

struct StreetSeriesView: View {
    @ObservedObject var session: GameSession
    let back: () -> Void

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 670
            let gap: CGFloat = narrow ? 7 : 10
            let rowHeight = min(126, max(70, (geo.size.height - 107 - gap * 2) / 3))
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(NitroPressStyle())
                    .accessibilityLabel("Back to main menu")
                    Text("STREET SERIES").font(.system(size: 22, weight: .black, design: .rounded))
                    Spacer()
                    Text("\(session.bestTimes.count) / \(StreetLevel.all.count) CLEAR")
                        .foregroundStyle(NitroTheme.cyan)
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: gap), GridItem(.flexible())], spacing: gap) {
                        ForEach(StreetLevel.all) { level in
                            stage(level, height: rowHeight, compact: narrow)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                Text("Free Ride earns 100 CR and 50 REP every 500 m. Each driver rank adds 500 CR.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .minimumScaleFactor(0.8).lineLimit(1)
            }
            .padding(.horizontal, narrow ? 10 : 22)
            .padding(.vertical, 10)
            .background(NitroTheme.background.opacity(0.82).ignoresSafeArea())
        }
    }

    private func stage(_ level: StreetLevel, height: CGFloat, compact: Bool) -> some View {
        let available = session.unlocked(level)
        let best = session.bestTimes[String(level.id)]
        let active = available && best == nil
        return Button { session.startLevel(level) } label: {
            HStack(spacing: compact ? 8 : 13) {
                Text(String(format: "%02d", level.id))
                    .font(.system(size: compact ? 25 : 34, weight: .black, design: .rounded))
                    .italic()
                    .foregroundStyle(available ? NitroTheme.cyan : .white.opacity(0.38))
                VStack(alignment: .leading, spacing: 4) {
                    Text(level.title).font(.system(size: compact ? 15 : 18, weight: .black, design: .rounded))
                    Text("\(level.objective) in \(level.seconds) s")
                        .font(.system(size: compact ? 11 : 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.82))
                    HStack(spacing: 8) {
                        Text("\(level.reward) CR").foregroundStyle(NitroTheme.orange)
                        if let best { Text(String(format: "BEST %.1f s", best)).foregroundStyle(NitroTheme.cyan) }
                    }
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                }
                Spacer(minLength: 0)
                Image(systemName: active ? "play.circle.fill" : available ? "checkmark.circle.fill" : "lock.fill")
                    .font(.system(size: active ? 26 : 18, weight: .bold))
                    .foregroundStyle(available ? NitroTheme.cyan : .white.opacity(0.55))
            }
            .padding(.horizontal, compact ? 10 : 16)
            .frame(height: height)
            .lineLimit(1).minimumScaleFactor(0.76)
            .background(active ? NitroTheme.cyan.opacity(0.16) : NitroTheme.panel.opacity(0.88),
                        in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15).strokeBorder(active ? NitroTheme.cyan : .white.opacity(0.14),
                                                                lineWidth: active ? 1.5 : 1)
            }
        }
        .buttonStyle(NitroPressStyle())
        .disabled(!available)
        .accessibilityLabel("Level \(level.id). \(level.title). \(level.objective) in \(level.seconds) seconds.")
    }
}
