import AVFoundation
import Foundation

/// Synthesized, royalty-free engine, boost, collision and electronic backing loop.
/// Generated PCM is used instead of shipping copyrighted tracks.
final class AudioDirector {
    static let shared = AudioDirector()
    enum Effect: String { case crash, checkpoint, nitro, police }

    private struct Players {
        let engine: AVAudioPlayer?
        let engineHigh: AVAudioPlayer?
        let music: AVAudioPlayer?
        let effects: [Effect: AVAudioPlayer]
    }

    private var players: Players?
    private var preparing = false
    private var pendingEffect: Effect?
    private var nitroWasActive = false
    private var lastRPM = -1
    private var lastSpeed = -1
    private var engineActive = false
    private var musicActive = false
    private var nextPlaybackCheck = 0.0

    private init() {}

    // The display link owns playback on main. Construct and prime a private
    // bank off the display thread, then hand it over in a single operation.
    func prepare() {
        guard players == nil, !preparing else { return }
        preparing = true
        DispatchQueue.global(qos: .userInitiated).async {
            let ready = Self.loadPlayers()
            DispatchQueue.main.async {
                self.players = ready
                self.preparing = false
                if let pending = self.pendingEffect {
                    self.pendingEffect = nil
                    self.play(pending)
                }
            }
        }
    }

    func update(speed: Int, rpm: Int, boosting: Bool, running: Bool,
                soundEnabled: Bool, musicEnabled: Bool) {
        guard let players else { prepare(); return }
        let engine = players.engine
        let engineHigh = players.engineHigh
        let shouldPlayEngine = running && soundEnabled
        if shouldPlayEngine && (rpm != lastRPM || speed != lastSpeed || !engineActive) {
            lastRPM = rpm
            lastSpeed = speed
            let blend = max(0, min(1, (Double(rpm) - 2400) / 4300))
            let gain = min(0.55, 0.21 + Double(speed) / 1300)
            engine?.rate = Float(max(0.7, min(1.65, Double(rpm) / 3500)))
            engine?.volume = Float(gain * (engineHigh == nil ? 1 : 1 - blend))
            engineHigh?.rate = Float(max(0.78, min(1.6, Double(rpm) / 5600)))
            engineHigh?.volume = Float(gain * blend)
        }

        // Recheck for interruptions occasionally. Play/pause changes and
        // boost presses still take effect on the very next display tick.
        let now = ProcessInfo.processInfo.systemUptime
        let retry = now >= nextPlaybackCheck
        if retry { nextPlaybackCheck = now + 0.5 }
        if engineActive != shouldPlayEngine || (retry && shouldPlayEngine) {
            engineActive = shouldPlayEngine
            if shouldPlayEngine {
                if engine?.isPlaying == false { engine?.play() }
                if engineHigh?.isPlaying == false { engineHigh?.play() }
            } else {
                engine?.pause()
                engineHigh?.pause()
            }
        }
        if musicActive != musicEnabled || (retry && musicEnabled) {
            musicActive = musicEnabled
            if musicEnabled {
                if players.music?.isPlaying == false { players.music?.play() }
            } else {
                players.music?.pause()
            }
        }

        if boosting && !nitroWasActive && shouldPlayEngine { play(.nitro) }
        nitroWasActive = boosting
    }

    func play(_ effect: Effect) {
        guard let players else {
            pendingEffect = effect
            prepare()
            return
        }
        guard let player = players.effects[effect] else { return }
        player.currentTime = 0
        player.play()
    }

    private static func loadPlayers() -> Players {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        let rate = 22_050
        let engine = bundledLoop("engine_low") ?? makePlayer(samples: tones(seconds: 0.50, rate: rate) { t in
            // 90 Hz and its harmonics form a smooth periodic motor timbre.
            let phase = 2 * Double.pi * 90 * t
            return 0.24 * sin(phase) + 0.12 * sin(phase * 2) + 0.08 * sin(phase * 3)
        }, loop: true, enableRate: true)
        let engineHigh = bundledLoop("engine_high")
        let beats = [110.0, 130.81, 164.81, 146.83, 110.0, 130.81, 196.0, 164.81]
        let music = makePlayer(samples: tones(seconds: 4, rate: rate) { t in
            let beat = Int(t * 2) % beats.count
            let f = beats[beat]
            let attack = min(1.0, (t * 2).truncatingRemainder(dividingBy: 1) * 8)
            let decay = exp(-4.0 * (t * 2).truncatingRemainder(dividingBy: 1))
            let bass = sin(2 * .pi * (f / 2) * t) * 0.24
            let arp = sin(2 * .pi * f * t) * 0.13 * attack * decay
            let kickPhase = (t * 2).truncatingRemainder(dividingBy: 1)
            let kick = sin(2 * .pi * (65 - kickPhase * 28) * kickPhase) * exp(-20 * kickPhase) * 0.20
            return bass + arp + kick
        }, loop: true)

        music?.volume = 0.13
        var effects: [Effect: AVAudioPlayer] = [:]
        effects[.checkpoint] = makePlayer(samples: tones(seconds: 0.18, rate: rate) { t in
            sin(2 * .pi * (680 + t * 900) * t) * exp(-13 * t) * 0.55
        })
        effects[.crash] = makePlayer(samples: tones(seconds: 0.20, rate: rate) { t in
            (sin(2 * .pi * 82 * t) + sin(2 * .pi * 141 * t)) * exp(-19 * t) * 0.48
        })
        effects[.nitro] = makePlayer(samples: tones(seconds: 0.35, rate: rate) { t in
            sin(2 * .pi * (180 + 920 * t) * t) * (1 - t) * 0.32
        })
        effects[.police] = makePlayer(samples: tones(seconds: 0.6, rate: rate) { t in
            sin(2 * .pi * (t.truncatingRemainder(dividingBy: 0.3) < 0.15 ? 750 : 570) * t) * 0.25
        })
        return Players(engine: engine, engineHigh: engineHigh, music: music, effects: effects)
    }

    private static func bundledLoop(_ name: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: name,
                                       withExtension: "wav",
                                       subdirectory: "Assets.scnassets/Audio"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.numberOfLoops = -1
        player.enableRate = true
        player.prepareToPlay()
        return player
    }

    private static func tones(seconds: Double, rate: Int, wave: (Double) -> Double) -> [Int16] {
        let count = Int(seconds * Double(rate))
        return (0..<count).map { n in
            let value = max(-0.9, min(0.9, wave(Double(n) / Double(rate))))
            return Int16(value * 32000).littleEndian
        }
    }

    private static func makePlayer(samples: [Int16], loop: Bool = false,
                                   enableRate: Bool = false) -> AVAudioPlayer? {
        let sampleRate: UInt32 = 22_050
        var data = Data(capacity: 44 + samples.count * 2)
        func appendString(_ value: String) { data.append(contentsOf: value.utf8) }
        func append16(_ value: UInt16) {
            let x = value.littleEndian
            data.append(UInt8(truncatingIfNeeded: x))
            data.append(UInt8(truncatingIfNeeded: x >> 8))
        }
        func append32(_ value: UInt32) {
            let x = value.littleEndian
            for offset in [0, 8, 16, 24] {
                data.append(UInt8(truncatingIfNeeded: x >> offset))
            }
        }
        let byteCount = UInt32(samples.count * 2)
        appendString("RIFF"); append32(byteCount + 36); appendString("WAVE")
        appendString("fmt "); append32(16); append16(1); append16(1)
        append32(sampleRate); append32(sampleRate * 2); append16(2); append16(16)
        appendString("data"); append32(byteCount)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }

        guard let player = try? AVAudioPlayer(data: data) else { return nil }
        player.numberOfLoops = loop ? -1 : 0
        player.enableRate = enableRate
        player.prepareToPlay()
        return player
    }
}
