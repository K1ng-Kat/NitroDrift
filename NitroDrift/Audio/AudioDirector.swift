import AVFoundation
import AudioToolbox
import Foundation

/// The display thread only publishes targets. A single source keeps playing
/// across menu and race transitions, so entering Free Ride starts no players.
final class AudioDirector {
    static let shared = AudioDirector()
    enum Effect: UInt8 { case crash = 1, checkpoint = 2, nitro = 4, police = 8 }

    // The audio thread never waits for a producer. If the mailbox is busy,
    // it keeps rendering with the previous targets until the next buffer.
    private final class Mailbox {
        private let lock = NSLock()
        private var settings = DriveAudioMixer.Settings()
        private var triggers: UInt8 = 0

        func publish(_ next: DriveAudioMixer.Settings? = nil, effect: Effect? = nil) {
            lock.lock()
            if let next { settings = next }
            if let effect { triggers |= effect.rawValue }
            lock.unlock()
        }

        func read(into mixer: DriveAudioMixer) {
            guard lock.try() else { return }
            let target = settings
            let effects = triggers
            triggers = 0
            lock.unlock()
            mixer.apply(target, effects: effects)
        }
    }

    private let mailbox = Mailbox()
    private let queue = DispatchQueue(label: "NitroDrift.Audio", qos: .userInitiated)
    private var graph: AVAudioEngine? // Owned by queue.
    private var prepared = false
    private var previous = DriveAudioMixer.Settings()
    private var nitroWasActive = false
    private var nextCheck = 0.0
    private init() {}

    func prepare() {
        guard !prepared else { return }
        prepared = true
        queue.async {
            self.graph = Self.makeGraph(mailbox: self.mailbox)
        }
    }

    func update(speed: Int, rpm: Int, boosting: Bool, running: Bool,
                soundEnabled: Bool, musicEnabled: Bool, engineVolume: Float, musicVolume: Float) {
        prepare()
        let target = DriveAudioMixer.Settings(rpm: rpm, speed: speed,
                                               engine: running && soundEnabled,
                                               music: musicEnabled, engineVolume: engineVolume, musicVolume: musicVolume)
        let boost = boosting && !nitroWasActive && target.engine
        nitroWasActive = boosting
        if target != previous || boost {
            mailbox.publish(target, effect: boost ? .nitro : nil)
        }
        let wasEnabled = previous.engine || previous.music
        previous = target
        let enabled = target.engine || target.music
        let now = ProcessInfo.processInfo.systemUptime
        if enabled != wasEnabled {
            // Give the mixer time to fade to silence before pausing hardware.
            nextCheck = enabled ? 0 : now + 0.15
        }
        guard now >= nextCheck else { return }
        nextCheck = enabled ? now + 0.5 : .infinity
        queue.async {
            if enabled && self.graph == nil {
                self.graph = Self.makeGraph(mailbox: self.mailbox)
            }
            guard let graph = self.graph else { return }
            if enabled {
                if !graph.isRunning && Self.hasOutput(graph) { try? graph.start() }
            } else if graph.isRunning {
                graph.pause()
            }
        }
    }

    func play(_ effect: Effect) {
        prepare()
        mailbox.publish(effect: effect)
    }

    // A route change can temporarily leave the output node unconfigured.
    // Defer connecting the mixer until the device can accept samples again.
    private static func hasOutput(_ graph: AVAudioEngine) -> Bool {
        let output = graph.outputNode.outputFormat(forBus: 0)
        return output.sampleRate > 0 && output.channelCount > 0
    }

    private static func makeGraph(mailbox: Mailbox) -> AVAudioEngine? {
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        let graph = AVAudioEngine()
        guard hasOutput(graph),
              let format = AVAudioFormat(standardFormatWithSampleRate: Double(DriveAudioMixer.rate),
                                         channels: 2) else { return nil }
        let mixer = DriveAudioMixer(low: bundledLoop("engine_low"), high: bundledLoop("engine_high"))
        let source = AVAudioSourceNode(format: format) { _, _, count, list in
            let channels = UnsafeMutableAudioBufferListPointer(list)
            guard channels.count == 2, let left = channels[0].mData,
                  let right = channels[1].mData else { return OSStatus(kAudio_ParamError) }
            mailbox.read(into: mixer)
            mixer.render(left: left.assumingMemoryBound(to: Float.self),
                         right: right.assumingMemoryBound(to: Float.self), count: Int(count))
            return noErr
        }
        graph.attach(source)
        graph.connect(source, to: graph.mainMixerNode, format: format)
        graph.prepare()
        return graph
    }

    // Preserve support for optional authored stereo engine recordings.
    private static func bundledLoop(_ name: String) -> DriveAudioMixer.Loop? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav",
                                        subdirectory: "Assets.scnassets/Audio"),
              let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false),
              let length = AVAudioFrameCount(exactly: file.length), length > 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: length),
              (try? file.read(into: buffer)) != nil, buffer.frameLength > 1,
              let planes = buffer.floatChannelData else { return nil }
        let left = planes[0]
        let right = file.processingFormat.channelCount > 1 ? planes[1] : left
        let samples = (0..<Int(buffer.frameLength)).map { SIMD2(left[$0], right[$0]) }
        return DriveAudioMixer.Loop(samples: samples, rate: file.processingFormat.sampleRate)
    }
}
