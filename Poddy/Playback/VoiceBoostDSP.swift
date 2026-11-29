import Foundation

/// Small, stateful speech-oriented DSP core.
///
/// This processor is deliberately independent of AVPlayer and UI. It is intended
/// to be called from an audio render callback after the MTAudioProcessingTap
/// lifecycle has been validated. Do not call it from a SwiftUI view.
final class VoiceBoostDSP {
    private struct Biquad {
        var b0: Double
        var b1: Double
        var b2: Double
        var a1: Double
        var a2: Double
        var z1 = 0.0
        var z2 = 0.0

        mutating func process(_ input: Double) -> Double {
            let output = b0 * input + z1
            z1 = b1 * input - a1 * output + z2
            z2 = b2 * input - a2 * output
            return output
        }
    }

    private var highPass: [Biquad]
    private var presence: [Biquad]
    private var envelope: [Double]
    private let sampleRate: Double
    private let channelCount: Int
    private let limiterRelease: Double
    private let limiterThreshold = 0.89
    private let maximumMakeupGain = 1.18

    init(sampleRate: Double, channelCount: Int) {
        self.sampleRate = max(8_000, sampleRate)
        self.channelCount = max(1, channelCount)
        self.highPass = Array(
            repeating: Self.highPassFilter(sampleRate: max(8_000, sampleRate), cutoff: 85),
            count: max(1, channelCount)
        )
        self.presence = Array(
            repeating: Self.peakingFilter(sampleRate: max(8_000, sampleRate), frequency: 2_600, gainDB: 2.0, bandwidth: 1.0),
            count: max(1, channelCount)
        )
        self.envelope = Array(repeating: 0, count: max(1, channelCount))
        self.limiterRelease = exp(-1.0 / (max(8_000, sampleRate) * 0.12))
    }

    /// Processes one non-interleaved Float32 channel buffer per channel.
    /// Buffer lengths must match. The caller owns all buffers and their lifetime.
    func process(channels: [[Float]], enabled: Bool) -> [[Float]] {
        guard enabled, channels.count == channelCount,
              let frameCount = channels.first?.count,
              channels.allSatisfy({ $0.count == frameCount }) else {
            return channels
        }

        var output = channels
        for channel in 0..<channelCount {
            for frame in 0..<frameCount {
                let input = Double(channels[channel][frame])
                var sample = highPass[channel].process(input)
                sample = presence[channel].process(sample)
                sample *= maximumMakeupGain

                let magnitude = abs(sample)
                if magnitude > envelope[channel] {
                    envelope[channel] = magnitude
                } else {
                    envelope[channel] = limiterRelease * envelope[channel]
                        + (1 - limiterRelease) * magnitude
                }

                let gain = envelope[channel] > limiterThreshold
                    ? limiterThreshold / max(envelope[channel], 0.000_001)
                    : 1.0
                let limited = sample * gain
                output[channel][frame] = Float(min(max(limited, -0.98), 0.98))
            }
        }
        return output
    }

    func reset() {
        for index in highPass.indices {
            highPass[index].z1 = 0
            highPass[index].z2 = 0
            presence[index].z1 = 0
            presence[index].z2 = 0
            envelope[index] = 0
        }
    }

    private static func highPassFilter(sampleRate: Double, cutoff: Double) -> Biquad {
        let omega = 2 * Double.pi * cutoff / sampleRate
        let cosine = cos(omega)
        let alpha = sin(omega) / (2 * 0.707)
        let a0 = 1 + alpha
        return Biquad(
            b0: ((1 + cosine) / 2) / a0,
            b1: (-(1 + cosine)) / a0,
            b2: ((1 + cosine) / 2) / a0,
            a1: (-2 * cosine) / a0,
            a2: (1 - alpha) / a0
        )
    }

    private static func peakingFilter(sampleRate: Double, frequency: Double, gainDB: Double, bandwidth: Double) -> Biquad {
        let amplitude = pow(10, gainDB / 40)
        let omega = 2 * Double.pi * frequency / sampleRate
        let cosine = cos(omega)
        let alpha = sin(omega) * sinh(log(2) / 2 * bandwidth * omega / max(sin(omega), 0.000_001))
        let a0 = 1 + alpha / amplitude
        return Biquad(
            b0: (1 + alpha * amplitude) / a0,
            b1: (-2 * cosine) / a0,
            b2: (1 - alpha * amplitude) / a0,
            a1: (-2 * cosine) / a0,
            a2: (1 - alpha / amplitude) / a0
        )
    }
}
