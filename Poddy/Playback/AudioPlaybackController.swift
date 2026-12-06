import AVFoundation
import MediaPlayer
import Combine
import Foundation
import UIKit
import ImageIO

@MainActor
final class AudioPlaybackController: ObservableObject {
    @Published private(set) var player = AVPlayer()
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var playbackRate: Float = {
        (UserDefaults.standard.object(forKey: "poddy.playbackRate") as? NSNumber)?.floatValue ?? 1.0
    }()
    @Published private(set) var errorMessage: String?
    @Published private(set) var playbackFinishedCount = 0
    @Published private(set) var voiceBoostEnabled = UserDefaults.standard.bool(forKey: "poddy.voiceBoostEnabled")
    @Published private(set) var sleepTimerRemaining: TimeInterval?
    @Published private(set) var sleepTimerEndsWithEpisode = false
    @Published private(set) var shouldStopQueueAfterCurrentEpisode = false

    private var sleepTimerTask: Task<Void, Never>?
    private var sleepTimerDeadline: Date?

    private var completionObserver: NSObjectProtocol?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var isRecoveringFromStall = false
    private var itemNotificationObservers: [NSObjectProtocol] = []
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var shouldResumeAfterInterruption = false
    private var shouldAutoplayWhenReady = false
    private var voiceBoostTap: VoiceBoostAudioTap?
    private var voiceBoostInstallGeneration = 0
    private var introSkipSeconds: TimeInterval = 0
    private var outroSkipSeconds: TimeInterval = 0
    private var didApplyIntroSkip = false
    private var didApplyOutroSkip = false
    private var artworkTask: Task<Void, Never>?
    private var artworkRequestID = UUID()
    private static let maximumArtworkBytes = 4 * 1_024 * 1_024

    init() {
        // UserDefaults may contain stale or malformed values from an older build.
        if !playbackRate.isFinite || !(0.5...3.0).contains(playbackRate) {
            playbackRate = 1.0
            UserDefaults.standard.set(Double(playbackRate), forKey: "poddy.playbackRate")
        }
        configureAudioSession()
        configureRemoteCommands()
        addPeriodicTimeObserver()
        observePlayerTimeControl()
        observePlaybackCompletion()
        observeAudioSessionEvents()
    }

    func load(url: URL, title: String, artist: String, artworkURL: String? = nil, startAt: TimeInterval = 0, introSkipSeconds: TimeInterval = 0, outroSkipSeconds: TimeInterval = 0, autoplay: Bool = true) {
        errorMessage = nil
        // A newly selected episode must not inherit an interruption's
        // automatic-resume permission from the episode that was playing before.
        shouldResumeAfterInterruption = false
        artworkTask?.cancel()
        artworkRequestID = UUID()
        let artworkID = artworkRequestID
        self.introSkipSeconds = introSkipSeconds.isFinite ? min(max(0, introSkipSeconds), 120) : 0
        self.outroSkipSeconds = outroSkipSeconds.isFinite ? min(max(0, outroSkipSeconds), 120) : 0
        didApplyIntroSkip = false
        didApplyOutroSkip = false
        statusObservation = nil
        shouldAutoplayWhenReady = autoplay
        player.pause()
        isPlaying = false
        let requestedStart = startAt.isFinite ? max(0, startAt) : 0
        currentTime = requestedStart
        duration = 0
        clearItemNotificationObservers()
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        observeItemFailures(item)
        installVoiceBoost(on: item)
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                if item.status == .failed {
                    self.shouldAutoplayWhenReady = false
                    self.isPlaying = false
                    self.errorMessage = item.error?.localizedDescription ?? "Avsnittet kunde inte spelas."
                    self.updatePlaybackState()
                } else if item.status == .readyToPlay {
                    let seconds = item.duration.seconds
                    self.duration = seconds.isFinite && seconds > 0 ? seconds : 0
                    let resumePosition = requestedStart <= 2 && self.introSkipSeconds > 0 ? max(requestedStart, self.introSkipSeconds) : requestedStart
                    let safeStart = self.duration > 0 ? min(resumePosition, self.duration) : resumePosition
                    self.didApplyIntroSkip = self.introSkipSeconds <= 0 || requestedStart > 2 || safeStart >= self.duration
                    self.updateNowPlaying(title: title, artist: artist, artworkURL: artworkURL, requestID: artworkID)
                    if safeStart > 0 {
                        self.player.seek(
                            to: CMTime(seconds: safeStart, preferredTimescale: 600),
                            toleranceBefore: .zero,
                            toleranceAfter: .zero
                        ) { _ in
                            Task { @MainActor [weak self, weak item] in
                                guard let self, let item,
                                      self.player.currentItem === item,
                                      self.shouldAutoplayWhenReady else { return }
                                self.shouldAutoplayWhenReady = false
                                self.play()
                            }
                        }
                    } else if self.shouldAutoplayWhenReady {
                        self.shouldAutoplayWhenReady = false
                        self.play()
                    }
                }
            }
        }
        updateNowPlaying(title: title, artist: artist, artworkURL: artworkURL, requestID: artworkID)
    }

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard let item = player.currentItem, item.status != .failed else {
            isPlaying = false
            return
        }
        if item.status == .unknown {
            shouldAutoplayWhenReady = true
            return
        }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        // A deliberate user retry clears stale interruption/session messages.
        errorMessage = nil
        isRecoveringFromStall = false
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        updatePlaybackState()
    }

    func pause() {
        shouldAutoplayWhenReady = false
        // An explicit pause is a user decision, including during an iOS audio
        // interruption. Do not restart unexpectedly when the interruption ends.
        shouldResumeAfterInterruption = false
        player.pause()
        isPlaying = false
        updatePlaybackState()
    }

    func setVoiceBoostEnabled(_ enabled: Bool) {
        voiceBoostEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "poddy.voiceBoostEnabled")
        if let voiceBoostTap {
            voiceBoostTap.setEnabled(enabled)
        } else if let item = player.currentItem {
            installVoiceBoost(on: item)
        }
    }

    private func installVoiceBoost(on item: AVPlayerItem) {
        voiceBoostInstallGeneration += 1
        let generation = voiceBoostInstallGeneration
        item.audioMix = nil
        voiceBoostTap = nil

        // Voice Boost is opt-in. Do not load audio tracks or create an
        // MTAudioProcessingTap during normal playback when the feature is off.
        guard voiceBoostEnabled else { return }

        Task { [weak self, weak item] in
            guard let self, let item else { return }
            let tap = await VoiceBoostAudioTap.install(on: item, enabled: self.voiceBoostEnabled)

            // A newer item or toggle may have started another installation while
            // the asset tracks were loading. Only the newest request may attach.
            guard self.voiceBoostInstallGeneration == generation,
                  self.player.currentItem === item else { return }

            guard let tap else {
                if self.voiceBoostEnabled {
                    self.errorMessage = "Voice Boost kunde inte aktiveras för det här avsnittet."
                }
                return
            }

            tap.setEnabled(self.voiceBoostEnabled)
            tap.attach(to: item)
            self.voiceBoostTap = tap
            self.errorMessage = nil
        }
    }

    func setRate(_ rate: Float) {
        playbackRate = rate.isFinite ? min(max(rate, 0.5), 3.0) : 1.0
        UserDefaults.standard.set(Double(playbackRate), forKey: "poddy.playbackRate")
        if isPlaying { player.rate = playbackRate }
        updatePlaybackState()
    }

    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite,
              let item = player.currentItem,
              item.status == .readyToPlay else { return }
        let nonNegative = max(0, seconds)
        let bounded = duration.isFinite && duration > 0 ? min(nonNegative, duration) : nonNegative
        let target = CMTime(seconds: bounded, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(by seconds: TimeInterval) {
        seek(to: currentTime + seconds)
    }

    func setSleepTimer(minutes: Int) {
        shouldStopQueueAfterCurrentEpisode = false
        sleepTimerTask?.cancel()
        sleepTimerEndsWithEpisode = false
        // Keep the timer within a sensible range and avoid integer overflow
        // if an invalid value is ever supplied by a caller.
        let safeMinutes = min(max(1, minutes), 24 * 60)
        let duration = TimeInterval(safeMinutes) * 60
        sleepTimerDeadline = Date().addingTimeInterval(duration)
        sleepTimerRemaining = duration
        sleepTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled,
                      let deadline = self.sleepTimerDeadline else { return }
                let remaining = deadline.timeIntervalSinceNow
                self.sleepTimerRemaining = max(0, remaining)
                if remaining <= 0 {
                    self.pause()
                    self.clearSleepTimer()
                    return
                }
            }
        }
    }

    func setSleepTimerForEndOfEpisode() {
        shouldStopQueueAfterCurrentEpisode = false
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerDeadline = nil
        sleepTimerRemaining = nil
        sleepTimerEndsWithEpisode = true
    }

    func cancelSleepTimer() {
        clearSleepTimer()
    }

    func consumeQueueStopAfterCurrentEpisode() -> Bool {
        let shouldStop = shouldStopQueueAfterCurrentEpisode
        shouldStopQueueAfterCurrentEpisode = false
        return shouldStop
    }

    var sleepTimerLabel: String {
        if sleepTimerEndsWithEpisode { return "Avsnittsslut" }
        guard let remaining = sleepTimerRemaining else { return "Av" }
        let seconds = max(0, Int(remaining.rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func clearSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerDeadline = nil
        sleepTimerRemaining = nil
        sleepTimerEndsWithEpisode = false
    }

    /// Observe failures and stalls separately from normal end-of-item.
    /// This keeps the selected episode intact and exposes the actual AVPlayer
    /// failure instead of silently dropping the mini-player state.
    private func observeItemFailures(_ item: AVPlayerItem) {
        let center = NotificationCenter.default
        let stalled = center.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item else { return }
                self.errorMessage = "Uppspelningen har stannat tillfälligt. Poddy försöker återuppta ljudet."
            }
        }

        let failed = center.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] notification in
            let underlying = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item else { return }
                self.isPlaying = false
                self.errorMessage = underlying?.localizedDescription
                    ?? item.error?.localizedDescription
                    ?? "Uppspelningen avbröts innan avsnittet var färdigt."
                self.updatePlaybackState()
            }
        }

        let errorLog = center.addObserver(
            forName: .AVPlayerItemNewErrorLogEntry,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item,
                      let event = item.errorLog()?.events.last else { return }
                // Keep diagnostics concise; the full server URL can contain tokens.
                let code = event.errorStatusCode
                let comment = event.errorComment?.trimmingCharacters(in: .whitespacesAndNewlines)
                self.errorMessage = comment?.isEmpty == false
                    ? "Ljudfel (\(code)): \(comment!)"
                    : "Ljudfel från uppspelningskällan (\(code))."
            }
        }
        itemNotificationObservers = [stalled, failed, errorLog]
    }

    private func clearItemNotificationObservers() {
        for observer in itemNotificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        itemNotificationObservers.removeAll()
    }

    private func observePlaybackCompletion() {
        completionObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                guard let self,
                      let finishedItem = notification.object as? AVPlayerItem,
                      finishedItem === self.player.currentItem else { return }
                self.isPlaying = false
                self.currentTime = self.duration
                self.updatePlaybackState()
                self.playbackFinishedCount += 1
                if self.sleepTimerEndsWithEpisode {
                    // Do not advance to the next queued episode when the sleep timer expires.
                    self.shouldStopQueueAfterCurrentEpisode = true
                    self.clearSleepTimer()
                }
            }
        }
    }

    private func observeAudioSessionEvents() {
        let center = NotificationCenter.default
        interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let rawValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawValue) else { return }
            Task { @MainActor in
                guard let self else { return }
                if type == .began {
                    self.shouldResumeAfterInterruption = self.isPlaying
                    self.errorMessage = "iOS avbröt ljudsessionen. Poddy inväntar besked om automatisk återstart."
                    // AVPlayer/iOS handles the interruption pause. Do not call
                    // pause() here: doing so can turn a system interruption into
                    // an explicit user pause and interfere with resumption.
                } else if type == .ended {
                    let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                    let shouldResume = self.shouldResumeAfterInterruption && options.contains(.shouldResume)
                    self.shouldResumeAfterInterruption = false
                    if shouldResume {
                        self.play()
                    } else {
                        self.errorMessage = "Ljudavbrottet är över. Tryck på play för att fortsätta."
                    }
                }
            }
        }

        routeChangeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let rawValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawValue) else { return }
            Task { @MainActor in
                guard let self else { return }
                if reason == .oldDeviceUnavailable {
                    self.errorMessage = "Ljudutrustningen kopplades från. Uppspelningen pausades."
                    self.pause()
                }
            }
        }
    }

    private func configureAudioSession() {
        do {
            // Configure playback capability at launch, but do not activate the
            // shared audio session until the user actually starts listening.
            // play() activates it immediately before starting AVPlayer.
            try AVAudioSession.sharedInstance().setCategory(
                .playback,
                mode: .spokenAudio,
                options: [.allowAirPlay, .allowBluetoothA2DP]
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Keep the UI state aligned with AVPlayer's real transport state.
    /// The previous optimistic isPlaying flag could remain true while AVPlayer
    /// was actually waiting for media, hiding the reason audio had stopped.
    private func observePlayerTimeControl() {
        timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self else { return }
                switch player.timeControlStatus {
                case .playing:
                    self.isPlaying = true
                    if self.isRecoveringFromStall {
                        self.isRecoveringFromStall = false
                        self.errorMessage = nil
                    }
                case .waitingToPlayAtSpecifiedRate:
                    self.isPlaying = false
                    self.isRecoveringFromStall = true
                    let reason = player.reasonForWaitingToPlay.map { String(describing: $0) }
                    self.errorMessage = reason.map { "Poddy väntar på ljudet (\($0))." }
                        ?? "Poddy väntar på att ljuduppspelningen ska fortsätta."
                case .paused:
                    self.isPlaying = false
                @unknown default:
                    self.isPlaying = false
                }
                self.updatePlaybackState()
            }
        }
    }

    private func addPeriodicTimeObserver() {
        let interval = CMTime(seconds: 1.0, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self,
                      let item = self.player.currentItem,
                      item.status == .readyToPlay else { return }
                let seconds = time.seconds
                guard seconds.isFinite, seconds >= 0 else { return }
                self.currentTime = seconds
                if !self.didApplyOutroSkip, self.outroSkipSeconds > 0, self.duration > 0,
                   self.duration - seconds <= self.outroSkipSeconds, seconds < self.duration {
                    self.didApplyOutroSkip = true
                    self.seek(to: max(0, self.duration - 0.1))
                }
                self.updatePlaybackState()
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: 30) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: -15) }
            return .success
        }

        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }

        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
    }

    private func updatePlaybackState() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0
    }

    private func updateNowPlaying(title: String, artist: String, artworkURL: String?, requestID: UUID) {
        // load() publishes provisional metadata before AVPlayerItem is ready,
        // then publishes it again when duration becomes known. Cancel the
        // earlier artwork fetch so only the newest metadata update can install it.
        artworkTask?.cancel()
        artworkTask = nil

        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: playbackRate,
            MPMediaItemPropertyPlaybackDuration: duration
        ]

        guard let artworkURL, let url = URL(string: artworkURL),
              url.scheme == "https" || url.scheme == "http" else { return }
        artworkTask = Task { [weak self] in
            do {
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                request.timeoutInterval = 12
                // Stream artwork instead of using data(for:), which buffers an
                // unbounded response before we can inspect its size. Podcast feeds
                // are remote input; reject oversized images to protect memory.
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      http.expectedContentLength <= Int64(Self.maximumArtworkBytes) || http.expectedContentLength < 0 else {
                    return
                }

                var data = Data()
                let expectedSize = http.expectedContentLength > 0
                    ? Int(http.expectedContentLength)
                    : 256 * 1_024
                data.reserveCapacity(min(expectedSize, Self.maximumArtworkBytes))
                for try await byte in bytes {
                    guard !Task.isCancelled, data.count < Self.maximumArtworkBytes else { return }
                    data.append(byte)
                }

                guard !Task.isCancelled,
                      let imageSource = CGImageSourceCreateWithData(data as CFData, nil) else { return }
                let thumbnailOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1_200,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                    imageSource,
                    0,
                    thumbnailOptions as CFDictionary
                ), let self, self.artworkRequestID == requestID else { return }
                // Downsample before handing artwork to MediaPlayer. A small
                // compressed image can still decode to a very large bitmap.
                let image = UIImage(cgImage: thumbnail)
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                info[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            } catch {
                // Keep standard lock-screen controls available if artwork cannot load.
            }
        }
    }
}
