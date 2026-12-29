import AVFoundation
import CoreHaptics

/// Two short, damped resonators for ivory on felt and ivory on ivory.
/// No files, recording access, or changes to system audio settings.
final class Impacts {
    private var engine: AVAudioEngine?
    private var voices: [AVAudioPlayerNode] = []
    private var samples: [AVAudioPCMBuffer] = []
    private var next = 0
    private var tactile: CHHapticEngine?
    private var lastSound: TimeInterval = 0
    private var lastPulse: TimeInterval = 0
    private var sound = false
    private var haptics = false

    func prepare(sound: Bool, haptics: Bool) {
        self.sound = sound
        self.haptics = haptics
        if sound {
            if engine == nil { buildAudio() }
            if let engine, !engine.isRunning { try? engine.start() }
        }
        if haptics, CHHapticEngine.capabilitiesForHardware().supportsHaptics {
            if tactile == nil {
                tactile = try? CHHapticEngine()
                tactile?.playsHapticsOnly = true
                tactile?.isAutoShutdownEnabled = true
            }
            tactile?.start(completionHandler: nil)
        }
    }

    func stop() {
        engine?.pause()
        tactile?.stop(completionHandler: nil)
    }

    func strike(energy: Float, hard: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let force = min(1, max(0.15, energy))
        if sound, engine?.isRunning == true, !voices.isEmpty, now - lastSound > 0.035 {
            lastSound = now
            let player = voices[next]
            next = (next + 1) % voices.count
            player.volume = 0.62 * force
            player.scheduleBuffer(samples[(hard ? 3 : 0) + Int.random(in: 0..<3)], at: nil)
            if !player.isPlaying { player.play() }
        }
        if haptics, let tactile, now - lastPulse > 0.10 {
            lastPulse = now
            let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
                .init(parameterID: .hapticIntensity, value: 0.8 * force),
                .init(parameterID: .hapticSharpness, value: hard ? 0.85 : 0.4)
            ], relativeTime: 0)
            if let pattern = try? CHHapticPattern(events: [event], parameters: []) {
                try? tactile.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
            }
        }
    }

    private func buildAudio() {
        let audio = AVAudioEngine()
        let format = audio.mainMixerNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        let frames = AVAudioFrameCount(format.sampleRate * 0.085)
        var patches = [AVAudioPCMBuffer]()
        for (index, pitch) in [390.0, 440, 510, 1320, 1590, 1740].enumerated() {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  let channels = buffer.floatChannelData else { return }
            buffer.frameLength = frames
            for i in 0..<Int(frames) {
                let t = Double(i) / format.sampleRate
                let phase = 2 * Double.pi * pitch * t
                let body = sin(phase) * exp(-t * (index < 3 ? 80 : 135))
                let click = sin(phase * 2.31) * exp(-t * 220)
                let noise = Double.random(in: -1...1) * exp(-t * 420)
                let value = Float(0.38 * body + 0.22 * click + 0.38 * noise)
                for c in 0..<Int(format.channelCount) { channels[c][i] = value }
            }
            patches.append(buffer)
        }
        samples = patches
        for _ in 0..<4 {
            let player = AVAudioPlayerNode()
            audio.attach(player)
            audio.connect(player, to: audio.mainMixerNode, format: format)
            voices.append(player)
        }
        engine = audio
    }
}
