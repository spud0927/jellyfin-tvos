# Shuffle All

Long-press any poster that stands for a group of things — a genre, an actor, a series, a
collection, a library — and the menu offers **Shuffle All**. Everything under it plays in a
random order.

The order is drawn fresh on every press. Open Drama twice and you get two different running
orders; nothing is stored, and there is no seed.

## Where it appears

One entry in `BaseItemDtoPosterContextMenu` covers almost everything, because almost every
poster in the app is a `BaseItemDto` behind `PosterButton`. That single addition reaches:

- the Genres and Actors tabs
- **cast and crew rows on an item page** — `BaseItemPerson.makeBody` delegates to
  `BaseItemDto(person:)`, so a person poster *is* a `BaseItemDto` poster by the time the
  menu is built. Nothing in `ItemContentGroupProvider` had to change.
- series, seasons, collections and library tiles wherever they are shown

The one exception is the genre tile. `GenreLibraryElement` is not a `BaseItemDto` — it wears
another item's artwork — so it carries its own one-item menu, built from `genre` and never
from `posterItem`. Long-pressing Drama must not offer to mark the film lending it a poster
as watched.

## Where the code is

| File | What it holds |
|------|---------------|
| `Shared/Objects/ShuffleSource.swift` | What a shuffle draws from, and the one query that resolves it |
| `Shared/Extensions/JellyfinAPI/BaseItemDto/BaseItemDto+Shuffle.swift` | Which item types are shuffleable, and which source each maps to |
| `Shared/Components/ShuffleAllButton.swift` | The menu entry: resolve, then route to the player |
| `Shared/Objects/MediaPlayerManager/Supplements/ShuffleMediaPlayerQueue.swift` | The running order, next/previous wiring, and the in-player queue row |
| `Shared/Extensions/JellyfinAPI/BaseItemDto/BaseItemDto+Poster.swift` | The entry in the shared poster menu |
| `Shared/Objects/Libraries/GenresLibrary.swift` | `GenreLibraryElement.posterContextMenu` |

## Two shapes of container

`ShuffleSource` exists because "things grouped under this" means two different queries.

A series, season, box set, playlist or library **holds** its contents, so `parentID` plus
`isRecursive` finds them. A genre, person or studio holds nothing — they are attributes hung
off items — so they resolve through `genreIDs`, `personIDs` or `studioIDs` instead.

Both land in the same `/Items` request with `sortBy: [.random]`. Collapsing them early is what
keeps the button, the queue and the menu entry ignorant of which kind they are looking at.

## Constraints that shaped it

### The list is materialized up front

`EpisodeMediaPlayerQueue` asks the server what comes next as it goes. A shuffle cannot: there
is no "next" to ask for when the ordering is random, and asking twice gives two unrelated
answers. So the whole order comes down in one request, capped at 150 items — the same ceiling
`jellyfin-androidtv` uses in `SdkPlaybackHelper`.

The cost is a pause between pressing and the player opening, and there is nowhere in a context
menu to show that something is happening. One request keeps it short.

### The query must name its item types

`includeItemTypes` is set explicitly to `[.episode, .movie, .musicVideo, .video]` — never
`BaseItemKind.supportedCases`. This is the standing constraint from
[genres-and-actors.md](genres-and-actors.md): a box set carries the union of its members'
genres, so shuffling Drama would otherwise queue up collections the player cannot open.
`isRecursive` already flattens containers, so nothing is lost by excluding them.

### Position is found by id, not counted

The queue overlay can send the player to any entry, so an incrementing index would drift the
moment someone skipped ahead. `didReceive(newItem:)` looks the current item up in the list
each time `playbackItem` changes.

### Every entry starts from zero

Both the first item and each one after it are built with `playbackPositionTicks = .zero`. A
shuffle is not a continuation; dropping into the middle of a film because it was half-watched
months ago is not what was asked for. The first item needs the
`videoPlayer(provider:queue:)` overload to get this — `videoPlayer(item:)` resumes.

### Items come down light

`MediaPlayerItem.build` re-fetches whatever it plays through `getFullItem`, so asking for
`MinimumFields` here would buy 150 items' worth of stream, codec and container detail and
throw all of it away. Same trap as the genre poster sample.

## Known interaction: auto-advance honours the next-episode setting

`MediaPlayerManager._ended` and `UpNextCard` both gate advancing on
`authenticatedUser.data.configuration?.enableNextEpisodeAutoPlay`. That is a server-side
per-user setting, on by default, and it is checked for **any** queue — so with it turned off,
letting a shuffled item play out to its end stops there rather than rolling on.

That was left alone rather than special-cased: the same gate governs episode autoplay, and with
the setting on — the default — a shuffle behaves as a channel, with the up next card showing the
next random title thirty seconds out and Menu available to stop after this one.

**Seeking past the end is the exception.** A forward jump that reaches the end advances
regardless of the setting, because a press is an explicit request rather than automatic
continuation — see [seek-past-end.md](seek-past-end.md). So a viewer with autoplay off can still
drive a shuffle forward by hand, one press at a time.

## Deliberately not done

- **No shuffle for music.** `musicAlbum` and `musicArtist` are absent from `shuffleSource`, so
  no menu entry appears for them. `MediaPlayerManager` is a video player; a shuffle that
  resolved to audio would queue items it cannot open.
- **No re-shuffle mid-playback.** The order is fixed once drawn. Backing out and pressing
  Shuffle All again is the re-roll.
- **No shuffle button on the item detail page.** The long-press menu reaches every poster,
  including the one on the page that opened it.
- **150 is inherited, not measured.** It came from the Android client. Nothing here has been
  tested against a genre with more items than that.

## Verifying on device

Build, install and launch as in [genres-and-actors.md](genres-and-actors.md) — the Apple TV
still beats the simulator for anything focus-related, and a context menu is focus-related.

Checks worth running after any change here:

- Long-press a genre tile — the menu holds Shuffle All and nothing else
- Long-press a movie — no Shuffle All; long-press a series — Shuffle All present
- Long-press an actor in the Actors tab, then the same actor in a film's cast row — both offer
  it, and both play that person's filmography
- Shuffling the same genre twice gives a different first title
- Nothing in a shuffled genre is a collection
- Playback rolls into the next item on its own, and the queue row in the player shows the
  running order with the current entry marked
