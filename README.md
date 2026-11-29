# Poddy

A calm, modern podcast player for iPhone and iPad.

Poddy takes inspiration from the clarity of Overcast and the inbox workflow of Castro. The product principle is simple: make it effortless to discover, triage, queue, and listen to podcast episodes.

## Product direction

- **Platforms:** iPhone and iPad only for the initial release.
- **UI:** Light-first, modern, minimal, spacious, and native to Apple platforms.
- **Identity:** A friendly headphone-wearing mascot, with a play-symbol/headphone motif explored for the app icon.
- **Accent:** Warm orange against soft white, warm neutral, and graphite surfaces.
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

1. **Inbox** — the default landing screen.
2. **Library** — subscriptions and saved shows.
3. **Discover** — search and find podcasts.
4. **Settings** — playback, downloads, import/export, and app preferences.

The player should be globally accessible from a compact mini-player and expand into a full Now Playing screen.

## Development principles

- Build a dependable RSS and playback foundation before polishing secondary features.
- Keep inbox actions immediate, reversible where practical, and easy to understand.
- Prefer native SwiftUI patterns and accessibility support.
- Design iPhone and iPad layouts intentionally; do not simply stretch the phone UI.
- Keep the app light by default, with careful contrast and restrained orange accents.
- Do not add Apple Watch support in the initial scope.

## First milestones

1. Repository and Xcode project foundation.
2. Design system, app shell, and navigation.
3. RSS/Atom parsing and subscription persistence.
4. Inbox episode model and swipe actions.
5. Playback engine and Now Playing experience.
6. Queue, speed, Voice Boost, and silence trimming.
7. Downloads, OPML, and discovery.
8. iPad refinement, accessibility, and test builds.

## Versioning

Every distributed IPA build must receive a distinct, incremented build/version identifier so test installations can be distinguished reliably.
