import Foundation

/// Audio-clock state, used by the source node only. All samples are prepared
/// before playback. No file access, buffer allocation or seeking while driving.
final class DriveAudioMixer {
    static let rate = 22_050

    struct Settings: Equatable {
        var rpm = 900
        var speed = 0
        var engine = false
        var music = false
        var engineVolume: Float = 1
        var musicVolume: Float = 1
    }

    struct Loop {
        let samples: [SIMD2<Float>]
        let rate: Double
        var phase = 0.0

        mutating func next(speed: Double) -> SIMD2<Float> {
            let i = Int(phase)
            let j = i + 1 == samples.count ? 0 : i + 1
            let a = samples[i]
            let output = a + (samples[j] - a) * Float(phase - Double(i))
            phase += speed * rate / Double(DriveAudioMixer.rate)
            if phase >= Double(samples.count) {
                phase.formTruncatingRemainder(dividingBy: Double(samples.count))
            }
            return output
        }
    }

    private struct Voice {
        let samples: [Float]
        var position: Int

        init(seconds: Double, wave: (Double) -> Double) {
            let count = Int(seconds * Double(DriveAudioMixer.rate))
            samples = (0..<count).map {
                let t = Double($0) / Double(DriveAudioMixer.rate)
                return Float(wave(t) * envelope($0, count: count))
            }
            position = count
        }

        mutating func trigger() {
            // Rapid presses must not truncate a playing waveform.
            if position == samples.count { position = 0 }
        }

        mutating func next() -> Float {
            guard position < samples.count else { return 0 }
            position += 1
            return samples[position - 1]
        }
    }

    // A short smooth taper removes the jumps between notes and at one-shot
    // boundaries, including the transition from the final beat to the first.
    private static func envelope(_ index: Int, count: Int) -> Double {
        let x = min(1, Double(index) / 66, Double(count - index - 1) / 176)
        return x * x * (3 - 2 * x)
    }

    private var low: Loop
    private var high: Loop?
    private var musicIndex = 0
    private let music: [Float]
    private var checkpoint = Voice(seconds: 0.18) { t in
        sin(2 * .pi * (680 + t * 900) * t) * exp(-13 * t) * 0.55
    }
    private var crash = Voice(seconds: 0.20) { t in
        (sin(2 * .pi * 82 * t) + sin(2 * .pi * 141 * t)) * exp(-19 * t) * 0.48
    }
    private var nitro = Voice(seconds: 0.35) { t in
        sin(2 * .pi * (180 + 920 * t) * t) * (1 - t) * 0.32
    }
    private var police = Voice(seconds: 0.6) { t in
        sin(2 * .pi * (t.truncatingRemainder(dividingBy: 0.3) < 0.15 ? 750 : 570) * t) * 0.25
    }
    private var rpm = 900.0
    private var targetRPM = 900.0
    private var motorGain: Float = 0
    private var targetMotor: Float = 0
    private var musicGain: Float = 0
    private var targetMusic: Float = 0
    private var effectsGain: Float = 0
    private var targetEffects: Float = 0

    init(low: Loop? = nil, high: Loop? = nil) {
        let rate = Self.rate
        self.low = low ?? Loop(samples: (0..<(rate / 2)).map { n in
            // All harmonics complete an integer number of cycles per loop.
            let t = Double(n) / Double(rate)
            let phase = 2 * Double.pi * 90 * t
            let motor = 0.24 * sin(phase) + 0.12 * sin(phase * 2) + 0.08 * sin(phase * 3)
            let exhaust = 0.07 * sin(phase * 5) + 0.04 * sin(phase * 7) + 0.05 * sin(92 * .pi * t)
            return SIMD2(repeating: Float(motor + exhaust))
        }, rate: Double(rate))
        self.high = high

        // Keep the game's original backing loop and timing.
        let beats = [110.0, 130.81, 164.81, 146.83, 110.0, 130.81, 196.0, 164.81]
        let period = rate / 2
        music = (0..<(period * beats.count)).map { i in
            let t = Double(i) / Double(rate)
            let f = beats[i / period]
            let step = i % period
            let phase = Double(step) / Double(period)
            let attack = min(1, phase * 8)
            let decay = exp(-4 * phase)
            let bass = sin(2 * .pi * (f / 2) * t) * 0.24
            let arp = sin(2 * .pi * f * t) * 0.13 * attack * decay
            let kick = sin(2 * .pi * (65 - phase * 28) * phase) * exp(-20 * phase) * 0.20
            return Float((bass + arp + kick) * Self.envelope(step, count: period))
        }
    }

    func apply(_ settings: Settings, effects: UInt8) {
        targetRPM = Double(max(875, min(7050, settings.rpm)))
        targetMotor = settings.engine ? settings.engineVolume * min(0.50, 0.25 + Float(settings.speed) / 1300) : 0
        targetMusic = settings.music ? 0.13 * settings.musicVolume : 0
        targetEffects = settings.engine ? 0.65 * settings.engineVolume : 0
        guard settings.engine && effects != 0 else { return }
        if effects & AudioDirector.Effect.crash.rawValue != 0 { crash.trigger() }
        if effects & AudioDirector.Effect.checkpoint.rawValue != 0 { checkpoint.trigger() }
        if effects & AudioDirector.Effect.nitro.rawValue != 0 { nitro.trigger() }
        if effects & AudioDirector.Effect.police.rawValue != 0 { police.trigger() }
    }

    private func smooth(_ current: Float, _ target: Float) -> Float {
        let delta = target - current
        return abs(delta) < 0.00001 ? target : current + delta * 0.005
    }

    // Leave normal playback linear. Round off peaks if multiple one-shots
    // coincide, e.g. passing a checkpoint on a boosted collision.
    private func limit(_ sample: Float) -> Float {
        let excess = abs(sample) - 0.75
        guard excess > 0 else { return sample }
        let magnitude = 1 - 0.25 / (1 + 4 * excess)
        return sample < 0 ? -magnitude : magnitude
    }

    func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            // Keep phase continuous through telemetry updates, gearshifts and
            // frame drops. Smooth RPM over ~35 ms and gain over ~9 ms.
            rpm += (targetRPM - rpm) * 0.0013
            motorGain = smooth(motorGain, targetMotor)
            musicGain = smooth(musicGain, targetMusic)
            effectsGain = smooth(effectsGain, targetEffects)
            var motor = SIMD2<Float>.zero
            if motorGain != 0 {
                motor = low.next(speed: max(0.38, min(2.2, rpm / 3100)))
                if let upper = high?.next(speed: max(0.78, min(1.6, rpm / 5600))) {
                    motor += (upper - motor) * Float(max(0, min(1, (rpm - 2400) / 4300)))
                }
            }
            var mono = (checkpoint.next() + nitro.next() + crash.next() + police.next()) * effectsGain
            if musicGain != 0 {
                mono += music[musicIndex] * musicGain
                musicIndex = musicIndex + 1 == music.count ? 0 : musicIndex + 1
            }
            let output = motor * motorGain + SIMD2(repeating: mono)
            left[i] = limit(output.x)
            right[i] = limit(output.y)
        }
    }
}
