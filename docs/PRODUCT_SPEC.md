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


## Definitive mascot reference — exact approved image (2026-11-29)

The latest single-square mascot image uploaded by the user on 2026-11-29 is the **one definitive and exact Poddy mascot / app icon reference**. This supersedes any earlier generated mascot variations, sketches, SwiftUI approximations, or alternate character concepts. Do not reinterpret, redesign, simplify, or substitute it.

Match the reference exactly:
- One seated, plump, soft-touch cream-white character.
- Large vivid orange over-ear headphones, with dark brown padded inner ear cushions and dark padded headband.
- Smooth rounded head and body, short rounded arms and feet.
- Two closed upward-curving black smiling eyes and a small open happy mouth.
- A raised orange triangular play symbol centered on the chest.
- Saturated vivid orange background, composed as a rounded-square app icon.
- Soft 3D sculpted material, gentle highlights, realistic soft shadows and subtle texture.
- No text, wordmark, extra symbols, added limbs, alternate facial expression, or different body silhouette.

The exact uploaded image is the source of truth. Do not use the wider app-screen presentation board as a substitute for this icon. The wider board remains a separate reference for the app's interface layout and visual language.

Implementation requirement: use the original supplied image as the production app icon and mascot artwork. Do not draw a substitute mascot in SwiftUI. If the original binary asset is not present in the repository or asset catalog, keep that task explicitly pending until the exact image can be added; never fill the gap with a lookalike.## Definitive mascot reference — exact approved image (2026-11-29)

The latest single-square mascot image uploaded by the user on 2026-11-29 is the **one definitive and exact Poddy mascot / app icon reference**. This supersedes any earlier generated mascot variations, sketches, SwiftUI approximations, or alternate character concepts. Do not reinterpret, redesign, simplify, or substitute it.

Match the reference exactly:
- One seated, plump, soft-touch cream-white character.
- Large vivid orange over-ear headphones, with dark brown padded inner ear cushions and dark padded headband.
- Smooth rounded head and body, short rounded arms and feet.
- Two closed upward-curving black smiling eyes and a small open happy mouth.
- A raised orange triangular play symbol centered on the chest.
- Saturated vivid orange background, composed as a rounded-square app icon.
- Soft 3D sculpted material, gentle highlights, realistic soft shadows and subtle texture.
- No text, wordmark, extra symbols, added limbs, alternate facial expression, or different body silhouette.

The exact uploaded image is the source of truth. Do not use the wider app-screen presentation board as a substitute for this icon. The wider board remains a separate reference for the app's interface layout and visual language.

Implementation requirement: use the original supplied image as the production app icon and mascot artwork. Do not draw a substitute mascot in SwiftUI. If the original binary asset is not present in the repository or asset catalog, keep that task explicitly pending until the exact image can be added; never fill the gap with a lookalike.


## Poddy 1.0 scope and delivery priorities

The immediate objective is a stable, usable podcast client for iPhone and iPad. Prioritize core reliability over feature breadth.

### Required for the first usable release
1. Persistent podcast subscriptions and reliable RSS refresh.
2. Real feed episodes flowing into the inbox, with durable new / in-progress / played / saved / removed states.
3. Reliable audio streaming and background playback.
4. Lock-screen / Control Center media controls, seeking, skip back/forward, and restored playback position.
5. Persistent listening queue.
6. Downloads and offline playback.
7. Working playback speed controls.
8. Voice Boost and Smart Speed, only when implemented and validated as actual audio processing.
9. OPML import/export.
10. Responsive iPhone and iPad layouts, accessibility, and regression testing.

### Explicitly deferred
- Smart Skip and ad-segment detection.
- Automatic advertising identification or skipping.
- Apple Watch.
- Advanced recommendation or social features.

Do not let deferred features interrupt the Poddy 1.0 delivery sequence. Each milestone should be built, tested, and documented before dependent work begins.


## Feed compatibility milestone — Atom support

The feed parser now handles both RSS item elements and Atom entry elements. It recognizes Atom entry IDs, published/updated timestamps, summary/content text, enclosure links, audio-typed links, and common feed artwork elements (image/logo/icon). RSS enclosure URLs and iTunes-style image hrefs continue to be handled.

Known limitations to validate in later testing:
- Some publishers use nonstandard XML layouts or unusual media namespaces.
- Rich XHTML Atom content may require a dedicated text collector to preserve nested markup text.
- Feed refresh is currently user-triggered; background refresh scheduling is not implemented.
