# Poddy — Technical architecture

## Initial application structure

The first implementation should be a native SwiftUI application with clear separation between presentation, domain models, persistence, feed ingestion, and playback.

Suggested source layout:

```
Poddy/
  App/
    PoddyApp.swift
    AppEnvironment.swift
  DesignSystem/
    Colors.swift
    Typography.swift
    Components/
  Features/
    Inbox/
    Library/
    Discover/
    Player/
    Settings/
  Domain/
    Models/
    Repositories/
    UseCases/
  Data/
    Persistence/
    RSS/
    Downloads/
  Playback/
    PlaybackController.swift
    AudioEffects/
  Resources/
    Assets.xcassets/
```

## Core domain models

- **Podcast**: stable identifier, title, author, artwork URL, feed URL, description, subscription date, refresh metadata.
- **Episode**: stable identifier, podcast identifier, title, summary, publication date, duration, enclosure URL, artwork URL, playback position, played state, inbox state, download state, chapter metadata.
- **PlaybackQueueItem**: episode identifier, ordering index, enqueue date.
- **PlaybackPreferences**: playback rate, skip intervals, Voice Boost state, Smart Speed state, sleep timer preference.
- **DownloadRecord**: episode identifier, local file location, download state, byte counts, last updated date.

Persist user-controlled state locally. Treat feed metadata as refreshable remote data and avoid using feed URLs as the only identity where a stable GUID or enclosure URL is available.

## RSS ingestion

1. Validate and normalize a supplied feed URL.
2. Fetch with URLSession and support conditional requests (ETag / Last-Modified) when available.
3. Parse RSS and Atom metadata without blocking the main actor.
4. Upsert podcast and episode metadata.
5. Preserve local playback, inbox, saved, and download state across feed refreshes.
6. Deduplicate using feed GUID first, then stable enclosure URL fallback.

Feed parsing must tolerate missing optional metadata and malformed individual items without failing the entire feed.

## Playback layer

Use AVFoundation for streaming and local playback. Keep a PlaybackController interface between the UI and AVPlayer so the implementation can evolve without coupling views to player internals.

The playback layer must own:
- Playback state and current episode.
- Queue and queue persistence.
- Periodic time observation and restoration.
- Audio session configuration and interruptions.
- Remote command center and Now Playing metadata.
- AirPlay-compatible playback.
- Background audio behavior.

Voice Boost and Smart Speed require deliberate technical validation. Do not represent a toggle as functional until the audio processing behavior is implemented and tested. Keep audio processing behind separate effect interfaces so the baseline player remains reliable.

## Persistence

Use SwiftData for local-first storage. Keep persistence access behind repositories so later iCloud synchronization does not leak into feature views or domain logic.

## iPhone and iPad

Use adaptive SwiftUI navigation:
- Compact width: tab-based or compact navigation with a persistent mini-player.
- Regular width: sidebar or split-view layout with inbox/list and detail/player context.
- Preserve the same episode actions and information hierarchy across both sizes.

## Quality gates

- Unit tests for RSS parsing, deduplication, and episode-state transitions.
- Tests for queue ordering and playback-position restoration.
- UI tests for inbox swipe actions and undo behavior.
- Accessibility labels and non-gesture alternatives for all swipe actions.
- Verify audio interruption, background playback, route changes, and AirPlay.
