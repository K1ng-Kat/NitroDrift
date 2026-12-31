import Foundation

/// Local time trial replays. One bounded recording per event or series level.
/// Sampling and playback use the same race clock as the results screen, so
/// pauses, slow frames and different display refresh rates never drift apart.
final class PersonalGhost {
    // x, z, heading, actual sample time. All supported devices use four
    // little-endian, 32-bit floats. Version the keys if this format changes.
    typealias Sample = SIMD4<Float>
    private static let rate = 12
    private static let limit = 500 * rate + 2
    private var key: String?
    private var recording = [Sample]()
    private var playback = [Sample]()
    private var index = 0

    private static func recordKey(_ mode: DriveMode, level: Int) -> String? {
        switch mode {
        case .series where (1...StreetLevel.all.count).contains(level): return "ghost.v1.stage.\(level)"
        case .sprint, .tour, .speedTraps: return "ghost.v1.\(mode.rawValue)"
        default: return nil
        }
    }

    static func hasRecord(_ mode: DriveMode, level: Int = 0) -> Bool {
        guard let key = recordKey(mode, level: level) else { return false }
        return UserDefaults.standard.data(forKey: key) != nil
    }

    func reset(_ session: GameSession) {
        key = nil
        index = 0
        recording.removeAll(keepingCapacity: true)
        playback.removeAll(keepingCapacity: true)
        // resetCar() changes the token but leaves the timer running. Never
        // interpolate through the teleport or erase the previous clean run.
        guard session.phase == .driving, session.mode != .cup, session.raceElapsed == 0,
              let id = session.courseRace.map({ CourseBook.ghostKey($0.course.code) })
                ?? Self.recordKey(session.mode, level: session.currentLevel.id) else { return }
        key = id
        recording.reserveCapacity(min(Self.limit, Int(session.sprintTime + 2) * Self.rate))
        recording.append(Sample(Float(session.playerX), Float(session.playerZ), Float(session.playerHeading), 0))

        let stride = MemoryLayout<Sample>.stride
        guard let data = UserDefaults.standard.data(forKey: id) else { return }
        if data.count.isMultiple(of: stride), (2...Self.limit).contains(data.count / stride) {
            playback = Array(repeating: .zero, count: data.count / stride)
            _ = playback.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            var previous: Float = -1
            let valid = playback.allSatisfy { p in
                defer { previous = p.w }
                return abs(p.x) <= 520 && abs(p.y) <= 520 && abs(p.z) <= 10_000 &&
                    p.w >= 0 && p.w <= 500 && p.w > previous
            }
            if valid && playback.first?.w == 0 { return }
        }
        // A malformed or truncated save should never affect the live race.
        playback.removeAll()
        UserDefaults.standard.removeObject(forKey: id)
    }

    func advance(_ session: GameSession, x: Double, z: Double, heading: Double) -> Sample? {
        guard let key else { return nil }
        let time = Float(session.raceElapsed)
        if let result = session.raceResult {
            self.key = nil
            // The leaderboard PB may predate recording or include a reset.
            // Always race the fastest complete run that can actually be replayed.
            if result.won && time < (playback.last?.w ?? .infinity),
               recording.count < Self.limit, time > 0 {
                let final = Sample(Float(x), Float(z), Float(heading), time)
                // A landmark can finish the event before the clock advances.
                if recording.last?.w == time { recording.removeLast() }
                recording.append(final)
                UserDefaults.standard.set(recording.withUnsafeBytes { Data($0) }, forKey: key)
            }
            return nil
        }

        if time * Float(Self.rate) >= Float(recording.count), recording.count < Self.limit {
            recording.append(Sample(Float(x), Float(z), Float(heading), time))
        }
        guard session.ghostEnabled, let end = playback.last, time < end.w else { return nil }
        while index + 1 < playback.count - 1 && playback[index + 1].w <= time { index += 1 }
        let a = playback[index], b = playback[index + 1]
        let t = (time - a.w) / (b.w - a.w)
        var pose = a + (b - a) * t
        // Take the short arc when a heading wraps between +π and -π.
        let turn = b.z - a.z
        if abs(turn) > .pi { pose.z = a.z + atan2(sin(turn), cos(turn)) * t }
        return pose
    }
}
