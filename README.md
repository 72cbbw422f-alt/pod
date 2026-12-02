# Poddy

A calm, modern podcast player for iPhone and iPad.

Poddy takes inspiration from the clarity of Overcast and the inbox workflow of Castro. The product principle is simple: make it effortless to discover, triage, queue, and listen to podcast episodes.

## Product direction

- **Platforms:** iPhone and iPad only for the initial release.
- **UI:** Light-first, modern, minimal, spacious, and native to Apple platforms.
- **Identity (locked):** Use the user-approved Poddy mascot reference: a joyful, seated cream-white rounded character with oversized orange over-ear headphones, dark inner ear cushions, closed smiling eyes, and a raised orange play triangle on its chest. The app icon is the character centered on a saturated warm-orange rounded-square background. Do not replace it with a generic headphone glyph or redraw it as a flat geometric symbol. Use the supplied reference artwork as the source of truth when preparing production assets.
- **Accent:** Warm vivid orange against warm off-white surfaces, with near-black / graphite typography. Avoid cool grey-heavy or dark-first styling.
- **Framework:** SwiftUI.
- **Persistence:** SwiftData, with a future path to iCloud sync.
- **Playback:** AVFoundation / AVPlayer-based playback layer, subject to validation for streaming and downloaded media.

## Core experience

### Inbox
The inbox is the primary home of Poddy. New episodes arrive here and can be handled quickly:
- Swipe an episode to mark it as played.
- Swipe the other direction to remove it from the inbox.
- Save episodes for later.
- Add episodes to the listening queue.
- Support multi-select and clear episode states: new, in progress, and played.

### Player
- Voice Boost.
- Smart Speed / silence trimming.
- Playback speed controls.
- Configurable skip-back and skip-forward intervals.
- Chapter support when provided by the feed or media.
- Sleep timer.
- AirPlay and system Now Playing integration.
- Persistent playback position and queue.

### Library and discovery
- Subscriptions and podcast details.
- Search and discovery, with Swedish and international podcasts in mind.
- RSS/Atom feed URL subscription.
- OPML import/export.
- Downloads and offline listening.

## Initial navigation

1. **Hem** — the editorial overview and continue-listening surface.
2. **Upptäck** — search and discover podcasts.
3. **Inkorg** — the episode triage workflow.
4. **Bibliotek** — podcast subscriptions and show archives.
5. **Mer** — queue, saved episodes, listening history, downloads, playlists, and global settings.

The compact mini-player sits above the tab bar. The full player can be minimised with a downward drag.

The player should be globally accessible from a compact mini-player and expand into a full Now Playing screen.

## Development principles

- Build a dependable RSS and playback foundation before polishing secondary features.
- Keep inbox actions immediate, reversible where practical, and easy to understand.
- Prefer native SwiftUI patterns and accessibility support.
- Design iPhone and iPad layouts intentionally; do not simply stretch the phone UI.
- Keep the app light by default: warm off-white canvas, crisp near-black text, orange controls and highlights, rounded white cards, generous spacing, and large podcast cover art. Match the user-approved visual reference.
- Do not add Apple Watch support in the initial scope.

## Poddy 1.0 — delivery order

The immediate goal is a stable, genuinely usable podcast app. New advanced ideas are deferred until the core experience is reliable.

1. Make RSS subscriptions persistent and robust; support refresh and feed error handling.
2. Connect real RSS episodes to the inbox and preserve episode states.
3. Finish reliable streaming playback, background audio, lock-screen controls, seeking, and playback-position restoration.
4. Validate automatic queue playback on device and implement configurable skip intervals.
5. Validate downloads and dependable offline playback, including cleanup and storage management.
6. Implement and validate Voice Boost and Smart Speed as real audio processing features.
7. Add OPML import/export for subscription lists, including Overcast-compatible OPML files.
8. Complete the iPad layout, accessibility, and regression testing.

**Deferred until after the core app is stable:** Smart Skip / ad-segment detection, automatic ad skipping, advanced recommendation systems, and Apple Watch support.

## Current development priority

Work in dependency order. Do not start a new advanced feature while a core milestone is incomplete or unstable. Prefer a small, testable increment and verify builds before moving on.

## Design and test gates (locked)

1. Complete the iPhone visual design first: integrate the approved original Poddy mascot in the app and as the app icon; finish Home, Discover, and the full player presentation.
2. Deliver **Design Test 1** only after all iPhone design work is complete. The user reviews the complete visual experience and requests any design corrections.
3. Do not begin the remaining technical feature work until the user explicitly approves the design.
4. Complete the technical work: mini-player behavior, inbox actions, downloads and safe cleanup, playlists, playback behavior, persistence, and regression coverage.
5. Deliver **Technical Test 2** only after the technical work and regression checks are complete.
6. Complete iPad-specific layout and validation last, after the iPhone app and technical scope are complete.

Pull-request CI may build and run tests, but it must not package or publish a test IPA. IPA packaging is reserved for an explicit manual workflow dispatch after the relevant user review gate. Keep PR #2 open and unmerged until the user has reviewed the complete design and explicitly approved it.

## Current prototype status

The current SwiftUI prototype includes:
- OPML import for nested podcast subscription lists (including Overcast exports), URL validation and duplicate-feed handling; global Settings now exposes OPML import/export and share-sheet export.
- Inbox-first tab navigation and the approved light visual direction.
- AVPlayer-backed playback controller, mini-player, and full player controls.
- RSS 2.0 and Atom feed parsing, including common audio enclosure/link forms.
- Manual RSS/Atom feed URL subscription and refresh.
- Apple Podcasts directory search with subscription through the published RSS feed URL.
- A shared podcast import/refresh service used by manual imports, directory subscriptions, and library refreshes.
- Import updates preserve playback position, played/saved/inbox state, and download references while refreshing episode metadata.
- Stable episode identifiers prevent duplicate imports; parser and import-service regression tests cover duplicate IDs, parser reuse, state preservation, and repeat imports.
- SwiftData persistence models for podcast subscriptions and episode state.
- Podcast subscriptions and parsed RSS episodes are saved locally.
- The inbox reads persisted RSS episodes and stores played, saved, and removed-from-inbox state.
- Manual refresh and pull-to-refresh update every subscribed RSS feed, merge new episodes without resetting user state, and record refresh timestamps.
- Unsubscribing removes the feed from the library without deleting its episode records, downloads, saved state, queue references, or playback positions.
- Playback can resume from the last locally saved position; position is persisted periodically and when playback pauses.
- XcodeGen project configuration and an unsigned iOS Simulator build workflow.

Important limitations still being addressed:
- The exact supplied production mascot image has been located in the user's Library, but the repository's current app-icon and logo assets still need to be replaced with that original binary asset. Do not substitute a generic symbol.
- Automatic/background refresh scheduling is not complete. OPML subscription import/export is implemented and requires CI and device validation. Episode downloads now save media files in the app's Application Support directory and playback prefers the local file when present. Queue playback and downloads still require device/offline validation.
- Voice Boost and Smart Speed are not yet connected to real audio processing. The current technical direction is documented in [Playback audio architecture](docs/PLAYBACK_AUDIO_ARCHITECTURE.md); AVPlayer remains the transport while an MTAudioProcessingTap prototype and OS compatibility are evaluated.
- Pull-request CI is configured to build the iOS Simulator target and run unit tests only. Archive, IPA packaging and artifact upload are restricted to a manual workflow dispatch after the relevant user review gate.

## Building locally

Install Xcode and XcodeGen, then run:

```sh
xcodegen generate
xcodebuild -project Poddy.xcodeproj -scheme Poddy -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## Versioning

The current source configuration is **1.0 (build 15)**. No new IPA is to be packaged until the complete iPhone design has been reviewed and explicitly approved. Every distributed IPA build must receive a distinct, incremented build number so test installations can be distinguished reliably.
