# Poddy — Product specification

## Product promise
A podcast app that feels effortless. The inbox is the place to process new episodes; the player gets out of the way and makes listening better.

## Audience and platforms
- Initial platforms: iPhone and iPad.
- No Apple Watch app in the initial release.
- Swedish-first product copy, while supporting international podcast feeds and metadata.

## Experience principles
1. Inbox-first: new episodes are visible and actionable without navigating into each show.
2. Fast triage: mark played, remove, save, and queue with clear swipe actions and accessible alternatives.
3. Listening quality: playback controls are easy to reach and preferences persist.
4. Calm visual hierarchy: light surfaces, generous spacing, readable typography, clear artwork, restrained orange accent.
5. Native behavior: support Dynamic Type, VoiceOver, keyboard and pointer affordances on iPad, and system media controls.

## Episode lifecycle
An episode can be:
- New in inbox
- In progress
- Saved for later
- Queued
- Played
- Removed from inbox

Inbox removal must not silently delete a subscription or downloaded media. The exact distinction between “remove from inbox” and “delete download” must be clear in the UI.

## Inbox interactions
- Swipe action: mark as played / unplayed.
- Swipe action: remove from inbox.
- Additional actions: save for later, add to queue, open show.
- Multi-select: mark played, remove, or queue selected episodes.
- Provide undo feedback for destructive or bulk actions where practical.

## Playback requirements
- Play, pause, seek, skip backward, skip forward.
- User-configurable skip intervals.
- Playback speed presets and custom selection.
- Voice Boost: improve speech intelligibility and perceived loudness, with on/off control.
- Smart Speed: reduce silence while preserving natural speech transitions.
- Sleep timer, including end-of-episode option.
- Chapter navigation when chapter metadata exists.
- Persistent queue and playback position.
- Background audio, lock-screen controls, AirPlay, and audio-session interruption handling.

## Content and data
- RSS 2.0 and Atom feed parsing where practical.
- Podcast artwork, show metadata, episode descriptions, publication dates, duration, enclosure URL, and explicit-content metadata when supplied.
- Manual feed URL subscription.
- OPML import/export.
- Local persistence first; architecture should allow future iCloud synchronization.
- Downloads with storage visibility and per-show download preferences.

## Discovery
Discovery should be designed as a separate capability from RSS subscription management. The initial implementation may begin with manual RSS subscriptions and search integration can follow once a reliable catalog source is selected.

## Design direction
- Light-first.
- Soft white / warm off-white backgrounds.
- Graphite text and controls.
- Warm orange accent.
- Friendly Poddy mascot used sparingly for empty states and helpful moments.
- App icon should work without text and remain legible at small sizes.

## Out of scope for initial release
- Apple Watch app.
- Social feeds and public user profiles.
- Complex recommendation algorithms.


## Locked visual identity — approved reference (2026-11-29)

The user explicitly approved the supplied Poddy mascot icon and full app-design board. These are the canonical visual references for all future implementation.

### Mascot and app icon
- A friendly, seated, cream-white rounded character.
- Oversized vivid-orange over-ear headphones with dark brown / charcoal inner cushions and headband padding.
- Simple closed, smiling eyes and an open, happy mouth.
- Orange triangular play symbol on the character's chest.
- App icon composition: mascot centered, filling most of a saturated orange rounded-square canvas; no wordmark or extra text.
- Preserve the 3D, soft-touch, subtly textured, softly lit character style. Do not substitute a flat SF Symbol, generic robot, or different mascot silhouette.

### App interface
- Light-first, warm off-white / ivory canvas.
- Vivid orange for primary actions, selected tabs, toggles, and small emphasis marks.
- Near-black typography and warm neutral dividers.
- Rounded white episode rows and controls, clear podcast cover artwork, generous whitespace.
- Inbox-first navigation with prominent episode rows and quick swipe actions.
- Full player: large cover art, title/show hierarchy, progress scrubber, skip controls, play/pause, and compact listening enhancements.
- Podcast library: clean cover-art grid with simple filters.
- Settings: plain, readable list rows with orange toggles and concise descriptions.
- Maintain a consistent visual language on iPhone and iPad; adapt layout rather than stretching phone screens.

### Asset handling
The uploaded mascot image is the approved source of truth for the icon/character. The uploaded multi-screen design board is the approved source of truth for the interface. Production asset catalog entries should be generated from the original mascot artwork, preserving its appearance; avoid approximating the mascot with SwiftUI shapes when the actual artwork is available.
