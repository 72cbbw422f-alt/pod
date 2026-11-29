import XCTest
@testable import Poddy

final class VoiceBoostDSPTests: XCTestCase {
    func testDisabledProcessingLeavesSamplesUnchanged() {
        let dsp = VoiceBoostDSP(sampleRate: 48_000, channelCount: 1)
        var samples: [Float] = [0.1, -0.2, 0.3, -0.4]

        samples.withUnsafeMutableBufferPointer { buffer in
            dsp.process(channel: 0, samples: buffer, enabled: false)
        }

        XCTAssertEqual(samples, [0.1, -0.2, 0.3, -0.4])
    }

    func testEnabledProcessingProducesFiniteBoundedSamples() {
        let dsp = VoiceBoostDSP(sampleRate: 48_000, channelCount: 1)
        var samples = (0..<4_096).map { index in
            Float(sin(Double(index) * 0.071) * 0.72)
        }

        samples.withUnsafeMutableBufferPointer { buffer in
            dsp.process(channel: 0, samples: buffer, enabled: true)
        }

        XCTAssertTrue(samples.allSatisfy { $0.isFinite })
        XCTAssertTrue(samples.allSatisfy { abs($0) <= 0.98 })
    }

    func testResetRestoresInitialFilterState() {
        let input = (0..<1_024).map { index in
            Float(sin(Double(index) * 0.043) * 0.4)
        }
        let dsp = VoiceBoostDSP(sampleRate: 44_100, channelCount: 1)
        var first = input
        first.withUnsafeMutableBufferPointer { buffer in
            dsp.process(channel: 0, samples: buffer, enabled: true)
        }

        dsp.reset()
        var second = input
        second.withUnsafeMutableBufferPointer { buffer in
            dsp.process(channel: 0, samples: buffer, enabled: true)
        }

        XCTAssertEqual(first, second)
    }
}
