# Poddy playback audio architecture

Updated: 2026-11-29

## Decision

Keep AVPlayer as the transport and streaming layer for the first implementation of Voice Boost. Investigate an AVPlayerItem audio-processing tap (MTAudioProcessingTap) before considering a wholesale AVAudioEngine/AVAudioPlayerNode rewrite.

This preserves the existing responsibilities already built around AVPlayer:
- HTTP audio playback and downloaded-file playback.
- Seeking, periodic time observation, and playback completion.
- Playback-rate control and pitch algorithm selection.
- Background audio session and system Now Playing / remote commands.
- Existing queue advancement and playback-position persistence.

## Apple platform findings

- AVPlayerItem exposes an audioMix property.
- AVMutableAudioMixInputParameters exposes audioTapProcessor, which can attach an MTAudioProcessingTap to an audio track.
- Apple's current documentation notes that the traditional AVAudioMix path is file-based and not supported for media served using HTTP Live Streaming.
- Apple's June 2026 HLS update describes a newer MTAudioProcessingTap setup using AVAudioMixInputParametersTrackMixID to process the mixed audio output of an AVPlayerItem, including multiple audio tracks and encoding formats, with FairPlay-protected audio excluded.

References:
- https://developer.apple.com/documentation/avfoundation/avplayeritem
- https://developer.apple.com/documentation/avfoundation/avmutableaudiomixinputparameters/audiotapprocessor
- https://developer.apple.com/documentation/MediaToolbox/MTAudioProcessingTap
- https://developer.apple.com/streaming/Whats-new-HLS.pdf

## Compatibility gate

Poddy currently targets iOS 17. Do not assume the June 2026 HLS tap behavior is available on that deployment target. Before enabling processing for streamed episodes:
1. Confirm the SDK symbol and runtime availability for AVAudioMixInputParametersTrackMixID and the new tap setup.
2. Keep the legacy/file-based tap path separate from the newer HLS path.
3. On unsupported OS versions or unsupported stream types, leave Voice Boost unavailable rather than silently claiming it is active.
4. Verify ordinary HTTP progressive audio, HLS, local downloaded files, AirPlay, Bluetooth, background playback, and queue transitions on real devices.

## Voice Boost implementation plan

### DSP core prototype (2026-11-29)

`Poddy/Playback/VoiceBoostDSP.swift` now contains an isolated, stateful Float32 DSP core. It applies a gentle 85 Hz high-pass filter, a +2 dB speech-presence peak around 2.6 kHz, conservative makeup gain, and a simple peak-envelope limiter. It processes one non-interleaved Float32 channel buffer in place, avoiding array creation in the per-buffer processing method, and preserves filter/limiter state between calls. The AVPlayer integration now lives in `Poddy/Playback/VoiceBoostAudioTap.swift`. It loads an audio track asynchronously, attaches an `MTAudioProcessingTap` through `AVMutableAudioMixInputParameters`, and processes Float32 non-interleaved buffers in place. The Now Playing screen has an on/off control and the preference is persisted. The tap remains installed for the active item and uses an atomic bypass flag when toggled, avoiding replacement of an in-use audio mix. This is a prototype path for media exposing a loadable audio track; it does not yet implement the newer HLS mix-wide `mixID` path. Unsupported sample formats are passed through unchanged. Audio quality, channel layout assumptions, callback lifetime, real-time behavior, and clipping characteristics still require build and device validation.


1. Keep tap creation, callback lifetime, and DSP state isolated from SwiftUI. The first implementation is in place but needs compile and device validation.
2. Start with a conservative speech-oriented DSP profile: gentle presence lift, restrained low-frequency cleanup, and output limiting to avoid clipping. Avoid aggressive automatic gain.
3. Keep the feature opt-in and bypassable. Switching it off must return the original signal without changing transport state or playback position. Do not mutate or replace an audio mix while it is in use; toggle the tap's real-time bypass state instead.
4. Measure peak level and verify no clipping or audible pumping across quiet speech, loud speech, music intros, and mixed audio.
5. Expose a real availability state to the UI only after the current media item has a supported processing path.

## Smart Speed follow-up

Smart Speed is a separate time-domain feature, not an equalizer. It needs silence detection and careful time mapping so the displayed playhead, chapter seeking, skip controls, and saved playback position remain coherent. Do not implement it by periodically jumping the AVPlayer seek position: that risks audible gaps and broken timeline behavior.

Evaluate a streaming-safe silence-removal strategy after the Voice Boost tap prototype has been validated.

## Explicit non-goals for this increment

- No claim of full media-format or HLS coverage until the mix-wide tap path is validated.
- No claim that Smart Speed is implemented.
- No AVAudioEngine migration without a demonstrated requirement.
- No change to the minimum iOS version until compatibility testing justifies it.

## Validation checklist

- [ ] Project builds with the configured iOS 17 deployment target.
- [ ] Tap callbacks are real-time safe: no blocking I/O, locks, or allocations in the render callback.
- [ ] Clamp each channel buffer to the actual rendered frame count before DSP processing.
- [ ] Confirm atomic bypass toggles repeatedly while audio is playing without glitches or transport changes.
- [ ] HLS mix-wide `mixID` path is implemented and availability-gated before claiming HLS support.
- [ ] Tap storage and callback lifetime remain valid until processing is stopped.
- [ ] Playback works with Voice Boost off and on.
- [ ] Unsupported HLS / OS combinations fall back cleanly.
- [ ] No regression in lock-screen controls, interruptions, route changes, seeking, queue completion, or saved position.
- [ ] iPhone and iPad layout remains unchanged.
