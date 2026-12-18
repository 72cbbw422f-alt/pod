import AVFoundation
import MediaPlayer
import Combine
import Foundation
import UIKit
import os

@MainActor
final class AudioPlaybackController: ObservableObject {
    private let playbackLogger = Logger(subsystem: "se.poddy.app", category: "AudioPlayback")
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
    @Published private(set) var voiceBoostStatus = UserDefaults.standard.bool(forKey: "poddy.voiceBoostEnabled") ? "Kontrollerar…" : "Av"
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
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var routeChangeObserver: NSObjectProtocol?
    private var shouldResumeAfterInterruption = false
    // Tracks listener intent separately from AVPlayer transport state. iOS may
    // pause AVPlayer before delivering the interruption notification.
    @Published private(set) var isPlaybackRequested = false
    private var wantsPlayback = false {
        didSet { isPlaybackRequested = wantsPlayback }
    }
    private var shouldAutoplayWhenReady = false
    private var voiceBoostTap: VoiceBoostAudioTap?
    private var voiceBoostFormatSupported: Bool?
    private var voiceBoostInstallGeneration = 0
    private var introSkipSeconds: TimeInterval = 0
    private var outroSkipSeconds: TimeInterval = 0
    private var didApplyIntroSkip = false
    private var didApplyOutroSkip = false
    private var artworkTask: Task<Void, Never>?
    private var artworkTaskRequestID: UUID?
    private var artworkRequestID = UUID()
    private var onPlaybackRateChange: ((Float) -> Void)?
    private var onVoiceBoostChange: ((Bool) -> Void)?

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

    func load(url: URL, title: String, artist: String, artworkURL: String? = nil, startAt: TimeInterval = 0, introSkipSeconds: TimeInterval = 0, outroSkipSeconds: TimeInterval = 0, playbackRate: Float? = nil, voiceBoostEnabled: Bool? = nil, onPlaybackRateChange: ((Float) -> Void)? = nil, onVoiceBoostChange: ((Bool) -> Void)? = nil, autoplay: Bool = true) {
        // Global playback defaults can be changed in Settings while this
        // long-lived controller is already alive. Refresh them for each new
        // episode so the next selection uses the latest saved preferences.
        let defaults = UserDefaults.standard
        self.onPlaybackRateChange = onPlaybackRateChange
        self.onVoiceBoostChange = onVoiceBoostChange
        let savedRate = playbackRate ?? ((defaults.object(forKey: "poddy.playbackRate") as? NSNumber)?.floatValue ?? 1.0)
        let hasExplicitPlaybackRate = playbackRate != nil
        if savedRate.isFinite && (0.5...3.0).contains(savedRate) {
            self.playbackRate = savedRate
        } else {
            self.playbackRate = 1.0
            if !hasExplicitPlaybackRate {
                defaults.set(Double(self.playbackRate), forKey: "poddy.playbackRate")
            }
        }
        self.voiceBoostEnabled = voiceBoostEnabled ?? defaults.bool(forKey: "poddy.voiceBoostEnabled")

        errorMessage = nil
        artworkTask?.cancel()
        artworkTask = nil
        artworkTaskRequestID = nil
        artworkRequestID = UUID()
        let artworkID = artworkRequestID
        self.introSkipSeconds = introSkipSeconds.isFinite ? min(max(0, introSkipSeconds), 120) : 0
        self.outroSkipSeconds = outroSkipSeconds.isFinite ? min(max(0, outroSkipSeconds), 120) : 0
        didApplyIntroSkip = false
        didApplyOutroSkip = false
        // Interruption and stall state belongs to the previous AVPlayerItem.
        // Do not let a new selection inherit an old route/interruption decision.
        shouldResumeAfterInterruption = false
        isRecoveringFromStall = false
        statusObservation = nil
        shouldAutoplayWhenReady = autoplay
        wantsPlayback = autoplay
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
                    self.wantsPlayback = false
                    self.isPlaying = false
                    self.deactivateAudioSession()
                    self.errorMessage = item.error?.localizedDescription ?? "Avsnittet kunde inte spelas."
                    self.updatePlaybackState()
                } else if item.status == .readyToPlay {
                    let seconds = item.duration.seconds
                    self.duration = seconds.isFinite && seconds > 0 ? seconds : 0
                    let resumePosition = requestedStart <= 2 && self.introSkipSeconds > 0 ? max(requestedStart, self.introSkipSeconds) : requestedStart
                    // A persisted position at (or effectively at) the end can be
                    // left behind by an interrupted completion/save cycle. Treat
                    // that as a completed stale position and start the newly
                    // selected episode from the beginning instead of displaying
                    // e.g. 3:59 / -0:00 immediately after pressing Play.
                    let hasValidDuration = self.duration.isFinite && self.duration > 0
                    let isAtOrPastEnd = hasValidDuration && resumePosition >= max(0, self.duration - 1.0)
                    let safeStart = isAtOrPastEnd ? 0 : (hasValidDuration ? min(resumePosition, self.duration) : resumePosition)
                    self.currentTime = safeStart
                    self.didApplyIntroSkip = self.introSkipSeconds <= 0 || requestedStart > 2 || safeStart >= self.duration
                    self.didApplyOutroSkip = false
                    self.updateNowPlaying(title: title, artist: artist, artworkURL: artworkURL, requestID: artworkID)
                    if safeStart > 0 {
                        self.player.seek(
                            to: CMTime(seconds: safeStart, preferredTimescale: 600),
                            toleranceBefore: .zero,
                            toleranceAfter: .zero
                        ) { _ in
                            Task { @MainActor in
                                guard self.player.currentItem === item,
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
        // Toggle the listener's requested state, not the AVPlayer's transient
        // transport state. During buffering isPlaying is false even though a
        // play request is active; using it here makes repeated taps ineffective.
        wantsPlayback ? pause() : play()
    }

    func play() {
        guard let item = player.currentItem, item.status != .failed else {
            wantsPlayback = false
            shouldAutoplayWhenReady = false
            isPlaying = false
            return
        }
        wantsPlayback = true
        if item.status == .unknown {
            shouldAutoplayWhenReady = true
            return
        }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // Do not retain a pending play request when iOS refuses to activate
            // the audio session. A later interruption/route event must not turn
            // this failed user action into an unexpected automatic restart.
            wantsPlayback = false
            shouldAutoplayWhenReady = false
            shouldResumeAfterInterruption = false
            isPlaying = false
            errorMessage = error.localizedDescription
            updatePlaybackState()
            return
        }
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        updatePlaybackState()
    }

    func pause() {
        wantsPlayback = false
        shouldAutoplayWhenReady = false
        // An explicit pause (including a headphone-route change) overrides any
        // pending system-interruption resume request. Without this reset, iOS
        // could send an interruption-ended event later and restart playback
        // against the listener's most recent action.
        shouldResumeAfterInterruption = false
        player.pause()
        isPlaying = false
        deactivateAudioSession()
        updatePlaybackState()
    }

    /// Fully releases a completed item when there is no next episode to play.
    /// Pausing intentionally does not call this: paused sessions remain resumable.
    func clearCompletedItem() {
        wantsPlayback = false
        shouldAutoplayWhenReady = false
        shouldResumeAfterInterruption = false
        isPlaying = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusObservation = nil
        clearItemNotificationObservers()
        voiceBoostInstallGeneration += 1
        voiceBoostTap = nil
        voiceBoostFormatSupported = nil
        artworkTask?.cancel()
        artworkTask = nil
        artworkTaskRequestID = nil
        artworkRequestID = UUID()
        currentTime = 0
        duration = 0
        errorMessage = nil
        deactivateAudioSession()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    /// Release the playback audio session after an explicit pause or completion
    /// so other audio apps can resume promptly. play() reactivates it on demand.
    private func deactivateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setActive(
                false,
                options: [.notifyOthersOnDeactivation]
            )
        } catch {
            // Deactivation is best-effort; it must not replace the playback state
            // or hide the original error from the listener.
        }
    }

    func setVoiceBoostEnabled(_ enabled: Bool) {
        voiceBoostEnabled = enabled
        voiceBoostStatus = enabled ? "Kontrollerar…" : "Av"
        if let onVoiceBoostChange { onVoiceBoostChange(enabled) }
        else { UserDefaults.standard.set(enabled, forKey: "poddy.voiceBoostEnabled") }
        if let voiceBoostTap {
            voiceBoostTap.setEnabled(enabled)
            if enabled {
                voiceBoostStatus = voiceBoostFormatSupported.map { $0 ? "Aktiv" : "Ej tillgänglig" } ?? "Kontrollerar…"
            }
        } else if let item = player.currentItem {
            installVoiceBoost(on: item)
        }
    }

    private func installVoiceBoost(on item: AVPlayerItem) {
        voiceBoostInstallGeneration += 1
        let generation = voiceBoostInstallGeneration
        item.audioMix = nil
        voiceBoostTap = nil
        voiceBoostFormatSupported = nil

        // Voice Boost is opt-in. Do not load audio tracks or create an
        // MTAudioProcessingTap during normal playback when the feature is off.
        guard voiceBoostEnabled else {
            voiceBoostStatus = "Av"
            return
        }

        voiceBoostStatus = "Kontrollerar…"
        Task { [weak self, weak item] in
            guard let self, let item else { return }
            let tap = await VoiceBoostAudioTap.install(
                on: item,
                enabled: self.voiceBoostEnabled,
                onFormatPrepared: { [weak self, weak item] isSupported in
                    Task { @MainActor [weak self, weak item] in
                        guard let self, let item,
                              self.voiceBoostInstallGeneration == generation,
                              self.player.currentItem === item,
                              self.voiceBoostEnabled else { return }
                        self.voiceBoostFormatSupported = isSupported
                        self.voiceBoostStatus = isSupported ? "Aktiv" : "Ej tillgänglig"
                    }
                }
            )

            // A newer item or toggle may have started another installation while
            // the asset tracks were loading. Only the newest request may attach.
            guard self.voiceBoostInstallGeneration == generation,
                  self.player.currentItem === item else { return }

            guard let tap else {
                if self.voiceBoostEnabled {
                    self.voiceBoostStatus = "Ej tillgänglig"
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
        if let onPlaybackRateChange { onPlaybackRateChange(playbackRate) }
        else { UserDefaults.standard.set(Double(playbackRate), forKey: "poddy.playbackRate") }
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
                // A terminal item failure is not a temporary stall. Clear the
                // listener's autoplay intent as well as the visible transport state,
                // otherwise a later interruption callback could unexpectedly restart
                // an item that has already failed.
                self.wantsPlayback = false
                self.shouldAutoplayWhenReady = false
                self.isPlaying = false
                self.player.pause()
                self.deactivateAudioSession()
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
                // Server error comments may contain signed URLs or access tokens.
                // Expose only the numeric status code in the UI.
                let code = event.errorStatusCode
                self.errorMessage = code > 0
                    ? "Ljudfel från uppspelningskällan (\(code))."
                    : "Ett ljudfel uppstod från uppspelningskällan."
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
                self.wantsPlayback = false
                self.shouldAutoplayWhenReady = false
                self.currentTime = self.duration
                self.deactivateAudioSession()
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
        let session = AVAudioSession.sharedInstance()

        if #available(iOS 27.0, *) {
            // iOS 27 models interruptions as session deactivation followed by
            // an explicit resumption recommendation. This avoids depending on
            // a legacy "ended" notification that may not arrive.
            let inactive = center.addObserver(
                forName: AVAudioSession.didBecomeInactiveNotification,
                object: session,
                queue: .main
            ) { [weak self] notification in
                guard let context = notification.userInfo?[AVAudioSession.deactivationContextKey]
                        as? AVAudioSession.DeactivationContext,
                      context.source == .system else { return }
                Task { @MainActor in
                    guard let self else { return }
                    self.playbackLogger.notice("Audio session became inactive; source=system, wantsPlayback=\(self.wantsPlayback, privacy: .public), voiceBoost=\(self.voiceBoostEnabled, privacy: .public)")
                    self.shouldResumeAfterInterruption = self.wantsPlayback
                    if self.shouldResumeAfterInterruption {
                        // Freeze AVPlayer's transport state while retaining listener intent.
                        // Calling pause() here deliberately avoids the public pause() method,
                        // which clears the pending automatic-resume decision.
                        self.player.pause()
                        self.isPlaying = false
                        self.errorMessage = "iOS avbröt ljudsessionen. Poddy inväntar besked om automatisk återstart."
                        self.updatePlaybackState()
                    }
                }
            }

            let recommendation = center.addObserver(
                forName: AVAudioSession.resumptionRecommendationNotification,
                object: session,
                queue: .main
            ) { [weak self] notification in
                guard let context = notification.userInfo?[AVAudioSession.resumptionContextKey]
                        as? AVAudioSession.ResumptionContext else { return }
                Task { @MainActor in
                    guard let self else { return }
                    self.playbackLogger.notice("Audio session resumption recommendation received; recommendation=\(String(describing: context.recommendation), privacy: .public), wantsPlayback=\(self.wantsPlayback, privacy: .public)")
                    switch context.recommendation {
                    case .shouldResume:
                        guard self.shouldResumeAfterInterruption,
                              self.wantsPlayback,
                              let interruptedItem = self.player.currentItem else {
                            self.shouldResumeAfterInterruption = false
                            return
                        }
                        self.shouldResumeAfterInterruption = false
                        await self.resumeAfterSystemInterruption(expectedItem: interruptedItem)
                    case .shouldNotResume:
                        self.shouldResumeAfterInterruption = false
                        if self.wantsPlayback {
                            self.errorMessage = "Ljudavbrottet är över. Tryck på play för att fortsätta."
                        }
                    @unknown default:
                        self.shouldResumeAfterInterruption = false
                    }
                }
            }
            lifecycleObservers = [inactive, recommendation]
        } else {
            // iOS 17–26 use the legacy interruption begin/end notifications.
            interruptionObserver = center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: session,
                queue: .main
            ) { [weak self] notification in
                guard let rawValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: rawValue) else { return }
                Task { @MainActor in
                    guard let self else { return }
                    if type == .began {
                        self.playbackLogger.notice("Audio interruption began; wantsPlayback=\(self.wantsPlayback, privacy: .public), voiceBoost=\(self.voiceBoostEnabled, privacy: .public)")
                        self.shouldResumeAfterInterruption = self.wantsPlayback
                        self.errorMessage = "iOS avbröt ljudsessionen. Poddy inväntar besked om automatisk återstart."
                    } else if type == .ended {
                        self.playbackLogger.notice("Audio interruption ended")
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
        }

        routeChangeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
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

    @available(iOS 27.0, *)
    private func resumeAfterSystemInterruption(expectedItem: AVPlayerItem) async {
        // Keep the interrupted episode and exact playback position. Activation
        // can suspend while iOS negotiates audio ownership, so re-check listener
        // intent and item identity after the await before starting AVPlayer.
        do {
            _ = try await AVAudioSession.sharedInstance().activate()
            guard wantsPlayback,
                  player.currentItem === expectedItem,
                  expectedItem.status == .readyToPlay else { return }
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
            errorMessage = nil
            updatePlaybackState()
        } catch {
            guard wantsPlayback, player.currentItem === expectedItem else { return }
            wantsPlayback = false
            isPlaying = false
            errorMessage = "Poddy kunde inte återuppta ljudet: \(error.localizedDescription)"
            updatePlaybackState()
        }
    }

    private func configureAudioSession() {
        do {
            // Configure playback capability at launch, but do not activate the
            // audio session until the user actually starts an episode. Activating
            // here can interrupt music or other audio merely by opening Poddy.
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
                    self.playbackLogger.debug("AVPlayer timeControlStatus=playing; voiceBoost=\(self.voiceBoostEnabled, privacy: .public)")
                    self.isPlaying = true
                    // A confirmed playing state means any earlier waiting,
                    // interruption, or transient playback error has recovered.
                    self.isRecoveringFromStall = false
                    self.errorMessage = nil
                case .waitingToPlayAtSpecifiedRate:
                    let waitingReason = player.reasonForWaitingToPlay.map { String(describing: $0) } ?? "unknown"
                    self.playbackLogger.notice("AVPlayer waiting; reason=\(waitingReason, privacy: .public), voiceBoost=\(self.voiceBoostEnabled, privacy: .public)")
                    self.isPlaying = false
                    self.isRecoveringFromStall = true
                    let reason = player.reasonForWaitingToPlay.map { String(describing: $0) }
                    self.errorMessage = reason.map { "Poddy väntar på ljudet (\($0))." }
                        ?? "Poddy väntar på att ljuduppspelningen ska fortsätta."
                case .paused:
                    self.playbackLogger.debug("AVPlayer timeControlStatus=paused; wantsPlayback=\(self.wantsPlayback, privacy: .public)")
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
        let forwardInterval = UserDefaults.standard.integer(forKey: "poddy.skipForwardSeconds")
        let backwardInterval = UserDefaults.standard.integer(forKey: "poddy.skipBackwardSeconds")
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: forwardInterval > 0 ? forwardInterval : 30)]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                let value = UserDefaults.standard.integer(forKey: "poddy.skipForwardSeconds")
                self?.skip(by: TimeInterval(value > 0 ? value : 30))
            }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: backwardInterval > 0 ? backwardInterval : 15)]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                let value = UserDefaults.standard.integer(forKey: "poddy.skipBackwardSeconds")
                self?.skip(by: -TimeInterval(value > 0 ? value : 15))
            }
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
        let nowPlayingCenter = MPNowPlayingInfoCenter.default()
        let existingArtwork = artworkTaskRequestID == requestID
            ? nowPlayingCenter.nowPlayingInfo?[MPMediaItemPropertyArtwork]
            : nil
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: playbackRate,
            MPMediaItemPropertyPlaybackDuration: duration
        ]
        // The ready-to-play callback updates duration after the initial load.
        // Preserve artwork already loaded for this same item when rebuilding metadata.
        if let existingArtwork {
            info[MPMediaItemPropertyArtwork] = existingArtwork
        }
        nowPlayingCenter.nowPlayingInfo = info

        guard let artworkURL, let url = URL(string: artworkURL),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              artworkTaskRequestID != requestID else { return }
        // load() and AVPlayer's ready-to-play callback both refresh Now Playing.
        // Reuse the in-flight artwork request instead of downloading it twice.
        artworkTaskRequestID = requestID
        artworkTask = Task { [weak self] in
            do {
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                request.timeoutInterval = 12
                request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                let maximumArtworkSize = 8 * 1_024 * 1_024
                let expectedSize = response.expectedContentLength
                guard !Task.isCancelled,
                      (response as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) == true,
                      response.mimeType?.lowercased().hasPrefix("image/") == true,
                      expectedSize <= 0 || expectedSize <= Int64(maximumArtworkSize) else { return }
                var data = Data()
                data.reserveCapacity(expectedSize > 0 ? Int(expectedSize) : 128 * 1_024)
                for try await byte in bytes {
                    try Task.checkCancellation()
                    guard data.count < maximumArtworkSize else { return }
                    data.append(byte)
                }
                guard !data.isEmpty,
                      let image = UIImage(data: data),
                      let self,
                      self.artworkRequestID == requestID else { return }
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
