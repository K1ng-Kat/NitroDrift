import SwiftUI

/// Thumb-first landscape controls. Easy Drive accelerates automatically; this
/// frees both thumbs for steering, controlled braking, drifting and boost.
/// All driving controls are native UIKit buttons supporting simultaneous touch.
struct DrivingHUD: View {
    @ObservedObject var session: GameSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 790
            let narrow = geo.size.width < 705
            let steerWidth: CGFloat = narrow ? 76 : compact ? 92 : 108
            let pedalWidth: CGFloat = narrow ? 62 : compact ? 72 : 84
            let controlHeight: CGFloat = compact ? 71 : 88
            let edge: CGFloat = narrow ? 8 : compact ? 12 : 23
            let spacing: CGFloat = narrow ? 5 : 9
            ZStack {
                if session.photoMode {
                    Color.clear.ignoresSafeArea().contentShape(Rectangle())
                        .onTapGesture { session.photoMode = false }
                        .accessibilityLabel("Return to pause menu")
                        .accessibilityAction(.escape) { session.photoMode = false }
                } else if session.isMapOpen {
                    CityMapView(session: session)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.14, anchor: UnitPoint(x: 0.77, y: 0.09)).combined(with: .opacity))
                } else {
                    VStack(spacing: 4) {
                        topHUD(compact: compact)
                        Spacer(minLength: 6)

                        // Keep the gauge beside the steering buttons and clear of the
                        // chase car. The car's projected width scales with scene height.
                        let gaugeX = (steerWidth + spacing) * 2
                        let room = geo.size.width / 2 - edge - gaugeX - geo.size.height * 0.19
                        HStack(alignment: .bottom, spacing: spacing) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: spacing) {
                                    HoldDriveButton(label: "LEFT", symbol: "arrowshape.left.fill",
                                                    color: NitroTheme.cyan,
                                                    width: steerWidth, height: controlHeight,
                                                    onPressed: { session.input.left = $0 })
                                        .frame(width: steerWidth, height: controlHeight)
                                    HoldDriveButton(label: "RIGHT", symbol: "arrowshape.right.fill",
                                                    color: NitroTheme.cyan,
                                                    width: steerWidth, height: controlHeight,
                                                    onPressed: { session.input.right = $0 })
                                        .frame(width: steerWidth, height: controlHeight)
                                }
                                Text(session.easyDrive ? "AUTO ACCELERATION" : "MANUAL THROTTLE")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(.white.opacity(0.65))
                            }

                            .overlay(alignment: .bottomLeading) {
                                // The overlay never changes the size or position of either
                                // control group, even with automatic throttle enabled.
                                DriveGauge(session: session, compact: compact || room < 110)
                                    .fixedSize()
                                    .offset(x: room < 82 ? 0 : gaugeX,
                                            y: room < 82 ? -controlHeight - 24 : 0)
                                    .allowsHitTesting(false)
                            }

                            Spacer(minLength: 2)

                            HStack(alignment: .bottom, spacing: spacing) {
                                HoldDriveButton(label: session.gear < 0 ? "REVERSE" : "BRAKE / R",
                                                symbol: session.gear < 0 ? "arrow.down.circle.fill" : "minus.circle.fill",
                                                color: NitroTheme.orange,
                                                width: pedalWidth, height: controlHeight,
                                                onPressed: { session.input.brake = $0 })
                                    .frame(width: pedalWidth, height: controlHeight)
                                HoldDriveButton(label: "DRIFT", symbol: "steeringwheel",
                                                color: NitroTheme.orange,
                                                width: pedalWidth, height: controlHeight,
                                                onPressed: { session.input.handbrake = $0 })
                                    .frame(width: pedalWidth, height: controlHeight)
                                VStack(spacing: 5) {
                                    HoldDriveButton(label: "NITRO", symbol: "bolt.fill",
                                                    color: NitroTheme.cyan,
                                                    width: pedalWidth, height: controlHeight - 11,
                                                    onPressed: { session.input.nitro = $0 })
                                        .frame(width: pedalWidth, height: controlHeight - 11)
                                    GeometryReader { progress in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(.white.opacity(0.17))
                                            Capsule().fill(NitroTheme.cyan)
                                                .frame(width: progress.size.width *
                                                    CGFloat(max(0, min(1, session.nitro / 100))))
                                        }
                                    }
                                    .frame(width: pedalWidth, height: 6)
                                    .allowsHitTesting(false)
                                }
                                if !session.easyDrive {
                                    HoldDriveButton(label: "GAS", symbol: "arrow.up.circle.fill",
                                                    color: NitroTheme.cyan,
                                                    width: pedalWidth, height: controlHeight,
                                                    onPressed: { session.input.gas = $0 })
                                        .frame(width: pedalWidth, height: controlHeight)
                                }
                            }
                        }
                        .padding(.bottom, compact ? 3 : 11)
                    }
                    .padding(.horizontal, edge)
                    .padding(.top, compact ? 3 : 10)
                }

                if !session.isPaused && !session.isMapOpen {
                    VStack {
                        if let message = session.toast {
                            Label(message,systemImage:"sparkles").foregroundStyle(.white)
                                .padding(.horizontal,14).frame(height:34)
                                .background(NitroTheme.background.opacity(0.92), in: Capsule())
                                .overlay { Capsule().strokeBorder(NitroTheme.orange) }
                        }
                        Spacer()
                    }
                    .font(.system(size:13,weight:.black,design:.rounded))
                    .padding(.top,compact ? 67 : 92).allowsHitTesting(false)
                }
                if session.isPaused && !session.photoMode {
                    Color.black.opacity(0.85).ignoresSafeArea()
                    GlassPanel {
                        VStack(spacing: 12) {
                            if let result = session.raceResult {
                                Text(result.title)
                                    .font(.system(size: 23, weight: .black, design: .rounded))
                                Text(session.eventSummary(result) + "  •  +\(result.reward) CR")
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundStyle(NitroTheme.cyan)
                                    .lineLimit(1).minimumScaleFactor(0.75)
                                if session.mode == .series && result.won &&
                                    session.currentLevel.id < StreetLevel.all.count {
                                    NitroButton(title: "Next level", symbol: "arrow.right", highlighted: true) {
                                        session.startLevel(StreetLevel.all[session.currentLevel.id])
                                    }
                                }
                                NitroButton(title: "Race again", symbol: "arrow.clockwise",
                                            highlighted: session.mode != .series || !result.won) {
                                    if session.mode == .online {
                                        session.goToMenu()
                                        session.phase = .leaderboard
                                    } else { session.start(session.mode) }
                                }
                            } else {
                                HStack {
                                    Text("PAUSED").italic()
                                        .font(.system(size: 24,weight:.black))
                                    Spacer()
                                    Button { session.photoMode = true } label: {
                                        Label("Photo",systemImage:"camera.fill")
                                            .font(.system(size:13,weight:.bold))
                                            .frame(height:42).padding(.horizontal,10)
                                            .background(.white.opacity(0.1),in:Capsule())
                                    }.buttonStyle(NitroPressStyle())
                                }
                                NitroButton(title: "Resume", symbol: "play.fill", highlighted: true) {
                                    session.togglePause()
                                }
                                NitroButton(title: "Restart", symbol: "arrow.clockwise") {
                                    session.start(session.mode)
                                }
                            }
                            NitroButton(title: "Main menu", symbol: "house.fill") {
                                session.goToMenu()
                            }
                        }
                        .frame(width: 224)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.19), value: session.isMapOpen)
        }
    }

    private func topHUD(compact: Bool) -> some View {
        HStack(spacing: compact ? 7 : 11) {
            actionIcon("pause.fill", accessibility: "Pause") { session.togglePause() }

            VStack(alignment: .leading, spacing: 1) {
                Text(session.district + (session.showFPS ? " · \(session.frameRate) FPS" : (session.weather == .rain ? " · RAIN" : "")))
                    .font(.system(size: compact ? 9 : 12, weight: .heavy, design: .monospaced))
                    .foregroundStyle(NitroTheme.cyan)
                HStack(spacing: 8) {
                    Text("\(session.cash) CR")
                    Text("·")
                    Text("\(session.driftScore) DRIFT")
                }
                .font(.system(size: compact ? 9 : 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.82))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))

            Spacer(minLength: 2)

            if let route = session.route, session.mode != .circuit && session.mode != .online {
                RouteReadout(route: route,compact:compact)
                Spacer(minLength:0)
            }
            Button { session.setMapOpen(true) } label: {
                MiniMapView(session: session)
                    .frame(width: compact ? 58 : 78, height: compact ? 58 : 78)
                    .background(.black.opacity(0.70))
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13).strokeBorder(NitroTheme.cyan.opacity(0.32))
                    }
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9, weight: .heavy)).padding(6)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(NitroPressStyle())
            .accessibilityLabel("Open city map, " + session.district)

            if session.mode != .freeRide {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(String(format: "%.1f SEC", session.sprintTime))
                        .font(.system(size: compact ? 15 : 22, weight: .black, design: .monospaced))
                        .foregroundStyle(session.sprintTime < 15 ? NitroTheme.orange : .white)
                    Text(detail)
                        .font(.system(size: compact ? 9 : 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 9))
            }

            actionIcon("camera.rotate.fill", accessibility: "Change camera") { session.cycleCamera() }
            actionIcon("arrow.counterclockwise", accessibility: "Reset car") { session.resetCar() }
        }
    }

    private var detail: String {
        switch session.mode {
        case .freeRide: return ""
        case .tour: return "SITE \(session.sitesPassed)/5"
        case .speedTraps: return "\(session.sitesPassed)/3  80+ KM/H"
        case .driftRush: return "\(session.rushScore)/500   ×\(session.multiplier)"
        case .series: return "L\(session.currentLevel.id)  " + session.currentLevel.score(session.levelScore)
        case .sprint: return "\(Int(session.sprintDistance)) / \(Int(session.sprintGoal)) M"
        case .pursuit: return "HEAT \(Int(session.heat))% • \(session.wantedLevel) STARS"
        case .circuit, .online:
            return "GATE \(session.raceCheckpoint)/\(session.raceCheckpointTotal)  \(session.nextGateDirection) \(session.nextGateDistance) M"
        }
    }

    private func actionIcon(_ symbol: String, accessibility: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(.black.opacity(0.73), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(NitroPressStyle())
        .accessibilityLabel(accessibility)
    }
}

private struct RouteReadout: View {
    let route: StreetRoute
    let compact: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName:route.symbol).font(.system(size:21,weight:.black))
                .foregroundStyle(NitroTheme.orange)
            VStack(alignment:.leading,spacing:2) {
                Text(route.name.uppercased()).font(.system(size:compact ? 11 : 14,weight:.heavy,design:.rounded))
                Text(route.next < 5 ? "NOW" : "\(route.next) M").font(.system(size:11,weight:.bold,design:.monospaced))
                    .foregroundStyle(NitroTheme.orange)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.66)
        .padding(.horizontal,10).padding(.vertical,6)
        .background(NitroTheme.background.opacity(0.9),in:RoundedRectangle(cornerRadius:10))
    }
}

private struct DriveGauge: View {
    @ObservedObject var session: GameSession
    let compact: Bool

    var body: some View {
        VStack(spacing: 1) {
            Text("\(session.useMPH ? Int((Double(session.speedKPH) / 1.609344).rounded()) : session.speedKPH)")
                .font(.system(size:compact ? 33 : 47,weight:.black))
                .fontWidth(.condensed).italic().monospacedDigit()
            HStack(spacing: 6) {
                Text(session.useMPH ? "MPH" : "KM/H")
                Text(session.gear < 0 ? "R" : "G\(session.gear)").foregroundStyle(NitroTheme.cyan)
            }
            .font(.system(size:10,weight:.black,design:.monospaced))
            HStack(spacing: 2) {
                ForEach(0..<14, id: \.self) { i in
                    Capsule().fill(i * 500 < session.engineRPM ? (i < 11 ? NitroTheme.cyan : NitroTheme.orange) : .white.opacity(0.3))
                }
            }.frame(width:compact ? 70 : 94,height:5).padding(.vertical,3)
            Text("\(session.engineRPM) RPM").font(.system(size:8,weight:.bold,design:.monospaced))
                .foregroundStyle(.white.opacity(0.8))
        }
        .frame(width: compact ? 82 : 110)
        .padding(.bottom, 6)
        .padding(.top, 2)
        .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 14))
    }
}
