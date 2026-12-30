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

struct StreetSeriesView: View {
    @ObservedObject var session: GameSession
    let back: () -> Void

    @State private var chapter = 0
    private var stars: Int {
        StreetLevel.all.reduce(0) { $0 + $1.stars(session.bestTimes[String($1.id)]) }
    }

    private func stages(_ index: Int) -> ArraySlice<StreetLevel> {
        StreetLevel.all.dropFirst(index * StreetLevel.perChapter).prefix(StreetLevel.perChapter)
    }

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 670 || geo.size.height < 350
            let gap: CGFloat = narrow ? 5 : 8
            let rowHeight = min(126, max(64, (geo.size.height - 110 - gap * 4) / 3))
            VStack(spacing: gap) {
                HStack(spacing: 12) {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(NitroPressStyle())
                    .accessibilityLabel("Back to main menu")
                    Text("STREET SERIES").font(.system(size: 22, weight: .black, design: .rounded)).italic()
                    Spacer()
                    Button { session.ghostEnabled.toggle() } label: {
                        Label(session.ghostEnabled ? "Ghost on" : "Ghost off", systemImage: "car.2.fill")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .padding(.horizontal, 12).frame(height: 38)
                            .background(.white.opacity(0.10), in: Capsule())
                            .foregroundStyle(session.ghostEnabled ? NitroTheme.cyan : Color.white.opacity(0.68))
                    }.buttonStyle(NitroPressStyle())
                    Label("\(stars)/\(StreetLevel.all.count * 3)", systemImage: "star.fill")
                        .foregroundStyle(NitroTheme.gold)
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                }
                HStack(spacing: gap) {
                    ForEach(StreetLevel.chapters.indices, id: \.self) { index in
                        chapterButton(index, compact: narrow || geo.size.width < 760)
                    }
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: gap), GridItem(.flexible())], spacing: gap) {
                        ForEach(stages(chapter)) { level in
                            stage(level, height: rowHeight, compact: narrow)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(chapter)
            }
            .padding(.horizontal, narrow ? 10 : 20)
            .padding(.vertical, 10)
            .background(NitroTheme.background.opacity(0.88).ignoresSafeArea())
        }
        .onAppear {
            let next = StreetLevel.all.first { session.bestTimes[String($0.id)] == nil }
            chapter = ((next?.id ?? StreetLevel.all.count) - 1) / StreetLevel.perChapter
        }
    }

    private func chapterButton(_ index: Int, compact: Bool) -> some View {
        let selected = index == chapter
        let cleared = stages(index).filter { session.bestTimes[String($0.id)] != nil }.count
        let locked = !session.unlocked(StreetLevel.all[index * StreetLevel.perChapter])
        return Button { chapter = index } label: {
            HStack(spacing: compact ? 3 : 5) {
                if !compact || locked || cleared == StreetLevel.perChapter {
                    Image(systemName: locked ? "lock.fill" : cleared == StreetLevel.perChapter
                          ? "checkmark.seal.fill" : "flag.checkered")
                }
                Text(StreetLevel.chapters[index].uppercased())
                    .font(.system(size: compact ? 12 : 14, weight: .black, design: .rounded))
                Spacer(minLength: 0)
                if !compact || !locked {
                    Text("\(cleared)/\(StreetLevel.perChapter)").monospacedDigit()
                }
            }
            .lineLimit(1).minimumScaleFactor(0.78)
            .font(.system(size: compact ? 11 : 12, weight: .bold, design: .rounded))
            .padding(.horizontal, compact ? 7 : 10).frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? NitroTheme.background : .white.opacity(0.8))
            .background(selected ? NitroTheme.cyan : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(NitroPressStyle())
        .accessibilityLabel("\(StreetLevel.chapters[index]), \(cleared) of \(StreetLevel.perChapter) cleared")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func stage(_ level: StreetLevel, height: CGFloat, compact: Bool) -> some View {
        let available = session.unlocked(level)
        let best = session.bestTimes[String(level.id)]
        let active = available && best == nil
        let combo = level.combined
        return Button { session.startLevel(level) } label: {
            HStack(spacing: compact ? 8 : 13) {
                Text(String(format: "%02d", level.id))
                    .font(.system(size: compact ? 25 : 34, weight: .black, design: .rounded))
                    .italic()
                    .foregroundStyle(available ? NitroTheme.cyan : .white.opacity(0.38))
                VStack(alignment: .leading, spacing: combo ? 2 : 4) {
                    HStack(spacing: 6) {
                        Text(level.title).font(.system(size: compact ? 14 : 17, weight: .black, design: .rounded))
                        if combo {
                            Text("\(level.seconds)s")
                                .font(.system(size: compact ? 10 : 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        if best != nil { StageStars(count: level.stars(best), size: compact ? 9 : 11) }
                    }
                    Text(combo ? level.objective : "\(level.objective) in \(level.seconds) s")
                        .font(.system(size: compact ? 11 : combo ? 12 : 13, weight: .medium, design: .rounded))
                        .lineLimit(combo ? 2 : 1).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                        .foregroundStyle(.white.opacity(0.85))
                    HStack(spacing: 8) {
                        Text("\(level.reward) CR").foregroundStyle(NitroTheme.orange)
                        if let best { Text(String(format: "PB %.1fs", best)).foregroundStyle(NitroTheme.cyan) }
                        Text("3★ \(level.goldTime)s").foregroundStyle(NitroTheme.gold)
                    }
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                }
                Spacer(minLength: 0)
                Image(systemName: active ? "play.circle.fill" : available ? "checkmark.circle.fill" : "lock.fill")
                    .font(.system(size: active ? 26 : 18, weight: .bold))
                    .foregroundStyle(available ? NitroTheme.cyan : .white.opacity(0.55))
            }
            .padding(.horizontal, compact ? 10 : 16)
            .frame(height: combo ? max(height, 76) : height)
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
