import AVFoundation
import AudioToolbox
import MediaToolbox
import Darwin
import os

/// Owns the processing tap for one AVPlayerItem. The tap is intentionally
/// installed on a concrete audio track; HLS mix-wide installation is a
/// separate compatibility path and is not enabled by this iOS 17 prototype.
final class VoiceBoostAudioTap {
    private static let logger = Logger(subsystem: "se.poddy.app", category: "VoiceBoostAudioTap")

    private final class State {
        var dsp: VoiceBoostDSP?
        private var enabled: Int32
        var channelCount = 0
        let onFormatPrepared: ((Bool) -> Void)?

        init(enabled: Bool, onFormatPrepared: ((Bool) -> Void)?) {
            self.enabled = enabled ? 1 : 0
            self.onFormatPrepared = onFormatPrepared
        }

        func setEnabled(_ enabled: Bool) {
            _ = OSAtomicCompareAndSwap32Barrier(enabled ? 0 : 1, enabled ? 1 : 0, &self.enabled)
        }

        var isEnabled: Bool {
            OSAtomicAdd32Barrier(0, &enabled) != 0
        }
    }

    private let state: State
    private var audioMix: AVMutableAudioMix?

    private init(state: State, audioMix: AVMutableAudioMix) {
        self.state = state
        self.audioMix = audioMix
    }

    func setEnabled(_ enabled: Bool) {
        state.setEnabled(enabled)
    }

    func attach(to item: AVPlayerItem) {
        item.audioMix = audioMix
    }

    static func install(
        on item: AVPlayerItem,
        enabled: Bool,
        onFormatPrepared: ((Bool) -> Void)? = nil
    ) async -> VoiceBoostAudioTap? {
        let tracks: [AVAssetTrack]
        do {
            tracks = try await item.asset.loadTracks(withMediaType: .audio)
        } catch {
            logger.error("Install failed: loading audio tracks failed: \\(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard let track = tracks.first else {
            logger.error("Install failed: asset contains no audio track")
            return nil
        }
        logger.info("Installing tap; enabled=\\(enabled, privacy: .public), audioTrackCount=\\(tracks.count, privacy: .public)")

        let state = State(enabled: enabled, onFormatPrepared: onFormatPrepared)
        let retainedState = Unmanaged.passRetained(state)

        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(retainedState.toOpaque()),
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<State>.fromOpaque(storage).release()
            },
            prepare: { tap, _, processingFormat in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let state = Unmanaged<State>.fromOpaque(storage).takeUnretainedValue()
                let format = processingFormat.pointee
                let channels = Int(format.mChannelsPerFrame)
                state.channelCount = channels
                // The first DSP version supports Float32, non-interleaved PCM only.
                // Unsupported formats are passed through unchanged.
                let isFloat32 = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
                    && format.mBitsPerChannel == 32
                    && (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
                let isSupported = isFloat32 && channels > 0 && format.mSampleRate.isFinite && format.mSampleRate > 0
                if isSupported {
                    state.dsp = VoiceBoostDSP(sampleRate: format.mSampleRate, channelCount: channels)
                } else {
                    state.dsp = nil
                }
                Self.logger.info("Tap prepared; supported=\\(isSupported, privacy: .public), sampleRate=\\(format.mSampleRate, privacy: .public), channels=\\(channels, privacy: .public), bits=\\(format.mBitsPerChannel, privacy: .public), flags=\\(format.mFormatFlags, privacy: .public)")
                state.onFormatPrepared?(isSupported)
            },
            unprepare: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let state = Unmanaged<State>.fromOpaque(storage).takeUnretainedValue()
                state.dsp?.reset()
                state.dsp = nil
                state.channelCount = 0
                Self.logger.notice("Tap unprepared by media pipeline")
            },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    numberFrames,
                    bufferListInOut,
                    flagsOut,
                    nil,
                    numberFramesOut
                )
                guard status == noErr else {
                    Self.logger.error("Source audio callback failed with status=\\(status, privacy: .public)")
                    return
                }

                let storage = MTAudioProcessingTapGetStorage(tap)
                let state = Unmanaged<State>.fromOpaque(storage).takeUnretainedValue()
                guard state.isEnabled, let dsp = state.dsp else { return }

                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                let renderedFrames = Int(numberFramesOut.pointee)
                guard renderedFrames > 0,
                      buffers.count == state.channelCount else { return }

                for channel in 0..<buffers.count {
                    let audioBuffer = buffers[channel]
                    guard audioBuffer.mNumberChannels == 1,
                          let data = audioBuffer.mData else { return }
                    let availableSamples = Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size
                    let sampleCount = min(renderedFrames, availableSamples)
                    guard sampleCount > 0 else { continue }
                    let samples = UnsafeMutableBufferPointer(
                        start: data.assumingMemoryBound(to: Float.self),
                        count: sampleCount
                    )
                    dsp.process(channel: channel, samples: samples, enabled: true)
                }
            }
        )

        // Newer Apple SDKs import the Create API as a retained Swift
        // reference instead of Unmanaged<MTAudioProcessingTap>. Keep the
        // managed optional so this compiles with the current SDK ownership
        // annotations and lets Swift balance the tap's lifetime.
        var tap: MTAudioProcessingTap?
        let creationStatus = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tap
        )
        guard creationStatus == noErr, let tap else {
            // The tap was not created, so its finalize callback will not run.
            logger.error("MTAudioProcessingTapCreate failed with status=\\(creationStatus, privacy: .public)")
            retainedState.release()
            return nil
        }
        let inputParameters = AVMutableAudioMixInputParameters(track: track)
        inputParameters.audioTapProcessor = tap

        let mix = AVMutableAudioMix()
        mix.inputParameters = [inputParameters]
        logger.info("Tap created successfully")
        return VoiceBoostAudioTap(state: state, audioMix: mix)
    }

}
