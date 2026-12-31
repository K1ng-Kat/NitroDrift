import SwiftUI

struct NitroDriftRootView: View {
    @EnvironmentObject private var session: GameSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var online = OnlineRacing.shared

    var body: some View {
        GeometryReader { size in
            ZStack {
                GameSceneView(session: session)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                if session.phase != .driving {
                    LinearGradient(
                        colors: [.black.opacity(0.68), .black.opacity(0.24), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }

                switch session.phase {
                case .menu:
                    DriveHome(session: session) { phase in
                        setMenuPhase(phase)
                        if phase == .leaderboard { online.authenticate() }
                    }.transition(.opacity)
                case .career:
                    CareerView(session: session) { setMenuPhase(.menu) }.transition(.opacity)
                case .dispatch:
                    DispatchBoard(session: session) { setMenuPhase(.menu) }.transition(.opacity)
                case .garage:
                    garage.transition(.opacity)
                case .settings:
                    DriveSettings(session: session) { setMenuPhase(.menu) }.transition(.opacity)
                case .events:
                    StreetEventsView(session: session) { setMenuPhase(.menu) }.transition(.opacity)
                case .cup:
                    GrandPrixView(session: session).transition(.opacity)
                case .lab:
                    RouteLab(session: session) { setMenuPhase(.events) }.transition(.opacity)
                case .levels:
                    StreetSeriesView(session: session) { setMenuPhase(.menu) }
                        .transition(.opacity)
                case .leaderboard:
                    leaderboard.transition(.opacity)
                case .driving:
                    DrivingHUD(session: session)
                    if !session.isDriveReady && !session.isPaused {
                        DriveLaunchCover().allowsHitTesting(false)
                    }
                }
            }
            .frame(width: size.size.width, height: size.size.height)
            .foregroundStyle(.white)
            .onAppear {
                let active = session
                online.onMatchReady = { [weak active] in active?.start(.online) }
                online.onMatchEnded = { [weak active] in
                    guard let active, active.phase == .driving, active.mode == .online else { return }
                    active.completeEvent(won: false, distance: active.raceCheckpoint,
                                         title: "OPPONENT LEFT", reward: 0)
                }
            }
        }
    }

    // Only non-driving menu navigation animates; racing input and HUD remain immediate.
    private func setMenuPhase(_ phase: GamePhase) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            session.phase = phase
        }
    }

    private var garage: some View {
        GarageView(session: session) { setMenuPhase(.menu) }
    }

    private func header(_ title: String) -> some View {
        HStack(spacing: 12) {
            Button {
                setMenuPhase(.menu)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .black))
                    .frame(width: 50, height: 50)
                    .contentShape(Rectangle())
                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(NitroPressStyle())
            .accessibilityLabel("Back to main menu")

            Text(title)
                .font(.system(size: 19, weight: .black, design: .rounded))
                .tracking(1.5)
        }
    }


    private var leaderboard: some View {
        HStack(alignment: .top) {
            GlassPanel {
                ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    header("ONLINE RACING")
                    Text(online.status)
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .foregroundStyle(online.authenticated ? NitroTheme.cyan : NitroTheme.orange)
                    Text("Connect to Game Center for two-player real-time checkpoint duels and rankings.")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.75))
                    NitroButton(title: online.authenticated ? "Find 1v1 match" : "Sign in", symbol: "person.2.fill",
                                highlighted: true) {
                        if online.authenticated { online.findMatch() }
                        else { online.authenticate() }
                    }
                    NitroButton(title: "Game Center rankings", symbol: "trophy.fill") {
                        online.showLeaderboards()
                    }
                    Text("Online play requires Game Center enabled for this app in App Store Connect. Opponents need compatible builds.")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .padding(2)
                }
                .scrollIndicators(.hidden)
            }
            .frame(width: 420)
            Spacer()
        }
        .padding(.horizontal, 25)
        .padding(.vertical, 10)
    }


}

#Preview {
    NitroDriftRootView()
        .environmentObject(GameSession())
}
