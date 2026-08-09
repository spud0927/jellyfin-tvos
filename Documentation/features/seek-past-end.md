# Seeking past the end

A forward remote press whose target reaches the end of the item **starts the next one
immediately**, instead of landing five seconds short and playing out the tail behind the up next
card.

With nothing to advance to — a movie, the last episode, the end of a shuffle — it falls back to
exactly the old behaviour: land five seconds short, play out, exit.

## Where the code is

| File | What it holds |
|------|---------------|
| `Shared/Objects/VideoPlayerJumpDistance.swift` | `Outcome` and `resolve` — the decision, kept free of view state |
| `Swiftfin tvOS/Views/VideoPlayer/PlaybackControls/Components/PlaybackControls+Scrubbing.swift` | The jump work item, `applyJump`, `advancePastEnd` |
| `Shared/Objects/MediaPlayerManager/MediaPlayerManager.swift` | `stopReportPosition`, `finishCurrentItem(at:)` |
| `Shared/Objects/MediaPlayerManager/MediaProgressObserver.swift` | Reads the override when the session ends |
| `Shared/Objects/VideoPlayerContainerState.swift` | `endJumpSessions()` |

`clamped` is untouched and still does the arithmetic; `resolve` wraps it and classifies the
result. Only the jump ladder and long jumps go through it — the scrubber, chapter select and the
remote command centre seek unclamped and are unaffected.

## The threshold is the whole guard window

`position + offset > runtime - endGuard`, not `>= runtime`.

The narrower rule would not have fixed anything. The complaint was "it plays the last five
seconds", and that *is* the clamp landing on `runtime - 5s`. A jump whose uncapped target is two
seconds short of the end is not past the runtime, so under the narrow rule it would still be
pulled back and the tail would still play.

Consequence, accepted knowingly: a forward press while *already* inside the guard now advances,
where it used to be a dead press (`clamped` returned `.zero` and nothing moved). To restore the
dead zone, add `position <= runtime - endGuard` to the guard in `resolve`.

## Watch state: report the runtime, don't mark played

This is the part that is not obvious from the code.

`MediaProgressObserver.endPlaybackSession` sends `positionTicks` from `manager.seconds`, and its
`$playbackItem` sink fires on **willSet**, so it reads the *outgoing* item's real position. Skip
from 37:00 of a 47:00 episode and the server hears 37:00 — under its completion threshold, so the
episode is left unwatched with a resume point, sitting in Continue Watching.

The obvious fix is `Paths.markPlayedItem` before advancing. **It does not work.** Jellyfin writes
a resume position from any mid-range stop report without clearing `Played`, so the item ends up
played *and* carrying a 37-minute resume point — out of Next Up, back in Continue Watching. The
two requests fire from separate `Task {}` blocks in the same turn, so ordering around it is a
coin flip.

Instead `advancePastEnd` calls `manager.finishCurrentItem(at: runtime)`, and the observer prefers
that override. A position at the runtime takes the server's completion branch, which sets
`Played` **and** zeroes the resume position — the server sees exactly what it sees when the tail
plays out normally, so nothing downstream learns a new state. Verified on device.

`stopReportPosition` is cleared in the `playbackItem` `didSet` (safe: the sink already ran on
willSet) and in `onError`, since a provider that fails never becomes the new item and would
otherwise leave the override to be spent on whatever stops next.

Rejected: assigning `manager.seconds = runtime` before advancing. `seconds` is owned by the
player's tick callback, and `_playNewItem` calls `proxy?.stop()` then awaits the provider before
assigning `playbackItem` — whether VLC emits a final tick in that gap is not knowable from this
repo. An explicit override cannot be clobbered.

## Which guards apply

`advancePastEnd` requires: not stopping, not `isAutoPlayCancelled`, not a live stream, a known
runtime, and a non-nil `queue?.nextItem`. Any failure falls back to the clamp.

- **`enableNextEpisodeAutoPlay` is deliberately not consulted.** It governs advancing *on its
  own* at the end of an item; a press is not that. Gating on it would leave a viewer who turned
  it off unable to ever seek past the end, which is the original complaint with an extra layer.
  Every other explicit advance in the app already ignores it (`PlayNextItemActionButton`,
  `playUpNextNow`).
- **`isAutoPlayCancelled` is honoured.** Dismissing the up next card with Menu is a statement
  about this item, made seconds ago. Falling back still takes the viewer to the end and exits,
  so honouring it costs nothing.

## Session coherence

Two things that bite because a jump can now change the item underneath itself:

- The work item captures `scheduledItemID` and bails if the item has changed. The existing
  `onChange(of: manager.item.id)` cancellation is a race — the sibling axis's work can already be
  past its deadline — and this closes it properly rather than working around it.
- `advancePastEnd` calls `containerState.endJumpSessions()` before advancing. Without it the
  two-second press accumulator survives into the next item and the first press there escalates
  to 60s or 120s instead of starting a fresh ladder.

## Verifying on device

Build, install and launch as in [genres-and-actors.md](genres-and-actors.md).

- Episode with a successor, ~2 min from the end, press right 3× fast: the next episode starts
  immediately, no tail and no card
- Sit 32s out and press right once — the case that distinguishes this threshold from the
  narrow one; it must advance
- From ~10 min out on a 45-min episode, then check the server: played, **no** resume position,
  gone from Continue Watching
- Let an episode run to its end untouched — card, countdown, advance, and the stop report still
  carries the real position
- A movie or last episode: lands 5s short, plays out, exits
- Dismiss the card with Menu, then jump past the end: expect the fallback, not an advance
- After an advance, press right once within two seconds: 30s, not 60 or 120
- Backward jumps at both ends behave exactly as before
