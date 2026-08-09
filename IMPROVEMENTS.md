# What Reefy adds on top of Swiftfin

Reefy is a tvOS-only fork of [Swiftfin](https://github.com/jellyfin/swiftfin). It tracks
upstream closely and rebases onto it rather than drifting — the current base is
**Swiftfin 1.5** (`7891e273`, Content Groups #2075), adopted 2026-07-26 and shipping as
Reefy 2.0.0.

Everything below is a deliberate divergence from that base. Anything not listed here
behaves the way upstream Swiftfin does.

Two things shape the list:

- **tvOS only.** Upstream splits effort across iOS and tvOS, and the big screen tends to
  come second. Several entries exist because a feature shipped for iOS and never got a
  tvOS entry point.
- **VLC only.** AVKit playback was removed on 2026-01-28. One player path means the
  player fixes below don't have to hold for two backends.

---

## Playback

**Up next card at the end of an episode.** Thirty seconds before the end, a card slides in with
the next episode's artwork, title, a countdown, and a Play affordance. Select or play jumps
straight there; Menu dismisses it and lets the episode finish and exit instead. Upstream advances
silently at end of file with no UI at all.

The countdown drives the advance itself rather than waiting on the player's ended event —
VLC sends that early, and when the reported position never quite reaches runtime it doesn't
arrive at all.

**Autoplay survives a short final position.** `_ended` only treats an ended event as a real end
of playback if the reported position is near the runtime, which upstream set at one second. VLC's
last report lands further out than that — measured at 1.35s on a real episode, and worse on a file
whose tail decodes badly — so the check missed every time and autoplay stopped instead of
advancing. Worse, the card's own countdown can't cover it: that fires on position reaching
runtime, which is the same thing not happening. `MediaPlayerManager.naturalEndTolerance` is five
seconds, wide enough to absorb the gap and narrow enough that a spurious ended from a seek or a
mid-item stream error is still ignored.

**Skip intro pill.** A pill in the bottom corner offers a jump to the end of an intro the server
has tagged, taken with select or play. Segments come from the server's Media Segments API
(Jellyfin 10.10+ with a segments plugin); without a plugin there are no intros to skip and the
pill never appears. Resolution lives in `VideoPlayerSkipAction.resolve`, deliberately free of
view state so it can be tested directly.

The pill used to offer Next Episode too, during the credits. That's merged into the up next card
now: a pill reading only "Next Episode" gave no idea what was coming, while the card already had
the artwork, the title, and the countdown and was missing only the action. One affordance in one
place, on the card's timing — the last thirty seconds — instead of a pill from two minutes out
that the card then replaced.

**Reliable episode transitions.** Upstream's end-of-item handler reads the current item and
the queue's next item *after* it may already have changed, so autoplay could stop instead of
advancing, or advance to the wrong episode. Reefy captures both up front, ignores an ended
event whose item no longer matches what's playing, ignores ended for live streams, and adds
a one-way stopping latch so exiting the player beats a late autoplay.

**Subtitle choice remembered per series.** Turning subs on or off carries to the next episode
and to future viewings, stored per user against the series id and matched by *language* —
stream indexes shift between episodes of the same show, so index matching doesn't survive an
episode change. Gated on the "Remember track selection" toggle that 1.5 added to settings but
never actually read. Preferred language and the server default still apply underneath.

**Menu doesn't drop you out of the app.** When the player overlay hides, every control goes
transparent and nothing in the container wants focus. Focus escapes, the Menu press never
reaches the player's handler, and tvOS treats it as unhandled — suspending the app to the
Home screen. An invisible focus anchor keeps the press inside the player.

**Toolbar edits don't disable autoplay.** Upstream #1888 wires the bar/menu button pickers to
write `enableNextEpisodeAutoPlay` on the Jellyfin account, so removing the AutoPlay button
from the toolbar silently turned autoplay off server-wide and undid the toggle in settings.
The settings toggle is now the only thing that writes that flag.

**Jump ladder on left and right.** Upstream seeks the configured jump interval multiplied by
the number of presses in a burst, so a long jump takes an unreasonable number of clicks. Reefy
replaces that with a fixed ladder — one press 30s, two 60s, three 120s, four 180s, five 300s,
and no further past that. The setting no longer applies on tvOS and its row is gone from
settings; iOS still reads it.

The escalation is also actually reachable now. Upstream resets the press counter *inside* the
250ms debounce, so the window was really "presses less than 250ms apart" and the upper steps
were unreachable at any natural cadence. The ladder value is now the session's running total
and each executed jump seeks only the part that hasn't gone in yet, so five presses total 300s
whether they arrive as one burst or spread across the accumulator's two-second window.

**Up and down seek ten minutes.** Up is +10 minutes, down is −10 minutes, accumulating the
same way. Under 30 minutes of runtime the distance becomes a third of the item instead, which
meets ten minutes exactly at the cutoff — a 22 minute episode moves 7:20 rather than being
crossed in two presses. Live streams keep plain focus movement.

Blocking the directions is done at focus level, not press level, and it has to be. tvOS resolves
the focus move *before* the press reaches the responder chain, so `pressesBegan` only reports a
press that has already moved focus — resolving it `.handled` cannot prevent anything. Left and
right hide this: nothing sits horizontally of the transport bar, so those presses fall through
to the handler whether or not suppression works. Down was the first direction with somewhere to
go, and it opened the supplement row before the handler ran, which then failed its own guard
because a supplement was suddenly presented. `shouldUpdateFocus(in:)` on the container refuses
vertical moves instead, exempting a presented supplement and the hold's own focus request.

Taking both directions cost the two rows the transport bar used to reach. The top toolbar is
gone from the tvOS overlay, and with it aspect fill, autoplay, play previous/next, and the
ellipsis menu holding audio, subtitles, playback speed, and playback settings. The supplement
row below survives behind a **hold on down**; a tap seeks. Holding asks for focus through
`isSupplementRowFocusRequested` rather than pressing into the row, keeping the existing order
where focus arrives first and presenting the supplement follows.

**Transport bar is focused from the first frame.** The slider is disabled while the item loads,
so it can't accept focus, and the request upstream makes in `onFirstAppear` is silently dropped
— nothing asked again once the slider could take it, leaving the bar unfocused for the whole
first item. Reefy re-asks when the manager reaches `.playback`. Jumps also no longer require
the bar to hold focus, only that no supplement is presented, since focusing a supplement tab
is what presents one; a jump pulls focus onto the slider as it goes in.

Distances, the short-item ratio, and the clamp live in `VideoPlayerJumpDistance`, free of view
state so they can be tested directly. A forward jump aimed into the last five seconds no longer
lands short of them — it hands off to the queue and starts the next item immediately, reporting
the one it left as finished so the server still records it watched. With nothing queued it falls
back to stopping five seconds short and playing out, which is what every jump used to do: at 30s
upstream's behaviour of landing exactly on runtime was tolerable, but at five and ten minutes it
trips end-of-file unpredictably. `jumpBackward` on the VLC proxy had no floor at all and could
hand VLC a negative target; it now clamps like `jumpForward` already did, on both platforms.

**Up next card and skip pill hold their size.** Both sit in the same stack as the transport bar,
and the card's poster was pinned in width only. `posterStyle` uses a `.fill` content mode, so its
height followed the parent's proposal — harmless while the toolbar was absorbing the stack's
slack, but once that went the poster grew into the space and took the card with it, squeezing the
pill below it out of view. The poster is sized in both dimensions now and both views take their
ideal height and no more.

**Position marker on the transport tick.** Upstream drops the chapter tick entirely while the
slider holds focus, leaving only the fill edge. Reefy keeps it on screen and colors it orange
so there's still a place marker while scrubbing.

**Episode name and year in the overlay title.** The subtitle carries season/episode, episode
name, and year, dropping whichever parts are missing. Movies pick up a year where they had no
subtitle at all.

---

## Home and libraries

**Home rows refresh after playback.** Nothing in upstream's player tells the rest of the app
that playback stopped, so Next Up and Continue Watching keep showing the episode you just
finished. Reefy awaits the stop report, re-reads the item, then posts the user-data change the
refresh machinery is already listening for. The await matters — posting first races the server
and reads back the pre-playback state.

**Filter bar on tvOS.** Upstream gives tvOS a cinematic background where iOS gets the filter
drawer, so there was no way to reach filters on the big screen at all. The filter stack is
already shared; this adds the entry point — a capsule per enabled filter, sitting above the
grid in the page flow.

---

## Interface

**Icon-only tab bar.** Six tabs with text ran most of the screen width. Icons only, with the
title revealed under the focus cursor. The title is passed to the style separately so
VoiceOver still announces the tab.

**Coral accent by default** (`#FF7F50`, sampled off the jellyfish in the app icon), replacing
upstream's purple in all three places it was baked in.

**Reefy identity** — bundle id, display name, `reefy://` URL scheme, app icon, top shelf art,
and logo throughout settings, about, and login.

---

## Correctness

**Per-user device id.** Signing in as a second user invalidated the first user's token, so
everything 401'd after a switch. Reefy generates a device id per sign-in and persists it in
the keychain beside the access token. Quick Connect uses the same client to initiate and
redeem, since the secret is redeemed against the device that started the exchange. Users
stored without one fall back to the legacy derived id. (Reefy #57)

**Release year off by one.** `premiereDateYear` used the format `YYYY` — the ISO *week*-based
year — so anything airing in the days either side of New Year reported the wrong year
everywhere a release year is shown. `yyyy` is the calendar year.

---

## Not yet carried forward

These shipped in the pre-rebase Reefy line (frozen at `reefy-1.4.3-final`) and have not been
ported to the 1.5 base. Listed so they don't get quietly forgotten.

| | Notes |
|---|---|
| Audio output mode setting | System Default / Auto / Stereo / Passthrough. Reefy #19, #55. Still advertised in `CHANGELOG.md`. |
| Pre-play subtitle picker | A captions menu next to Play on the item screen. Reefy #5. The in-player picker still works. |
| Menu at tab roots returns to Home | Separate from the in-player fix above. |
| Menu inside pushed settings screens | Focused menu rows eat the press and the app suspends. |
| Test target | `Swiftfin tvOS Tests/` was deleted by the rebase; roughly 480 lines of player and subtitle tests went with it. Restoring it needs `project.pbxproj` work. |
| Home refresh on foreground | The `didRequestGlobalRefresh` key still exists with nothing posting or observing it. |
| Toolbar action buttons | Removed from the tvOS overlay to free up/down for seeking. Aspect fill, autoplay, play previous/next, audio, subtitles, and playback speed have no tvOS entry point now. If they're wanted back it has to be somewhere other than a row above the transport bar. |

Deliberately **not** restored: auto-marking an episode played at 95%. It cleared the Next Up
row a little faster, but quitting at 95% marked the episode watched when you hadn't finished
it. The server decides watch state now.

---

## Verifying player changes

The player work above is focus- and timing-sensitive, and the tvOS simulator does not
reproduce either faithfully. Build to a real Apple TV before trusting any of it.
