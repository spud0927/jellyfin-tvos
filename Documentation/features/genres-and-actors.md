# Genres & Actors (tvOS)

Two tvOS tabs that open the library by genre and by actor. The tab bar is now:

```
Home · Genres · Actors · TV Shows · Movies · Settings
```

**Genres** shows every genre in the library, each tile wearing the poster of the newest film
in it. Selecting one opens a paged grid of everything in that genre, with the tvOS filter bar
for sort and year.

**Actors** shows everyone whose acting credits include something that isn't a series.
Selecting one opens the person page Swiftfin already had — headshot, born / died / birthplace,
then a filmography.

Actor detail needed no new code. A `.person` item already routes to `ItemView`, and
`ItemContentGroupProvider` builds the filmography via
`ItemTypeContentGroupProvider(parent: person)`, which maps to `personIDs` in the items query.
The only thing missing was a way in.

## Where the code is

| File | What it holds |
|------|---------------|
| `Shared/Objects/Libraries/GenresLibrary.swift` | Most of the work: `GenresLibrary`, the `GenreLibraryElement` tile type, artwork resolution, the launch prefetch, and the `ResolvedGenres` store |
| `Shared/Objects/Libraries/PeopleLibrary.swift` | Existed for iOS search; gained `personTypes`, an overridable `parent`, and a paging guard |
| `Shared/Coordinators/Tabs/TabItem.swift` | `TabItem.genres`, `TabItem.actors` |
| `Shared/Coordinators/Tabs/MainTabView.swift` | Both tabs in the tvOS branch, plus the `onFirstAppear` that starts the poster prefetch |

`GenresLibrary` was already in the tree as dead code — a complete `PagingLibrary` over
`/Genres` that nothing referenced. Most of the work below is what it took to make it
presentable.

## How a genre gets a picture

Jellyfin never generates genre artwork. Collections get a poster because the server builds a
BoxSet collage — but it builds it **on demand**, which is why the Collections tab stalls on
first load. Copying that mechanism would be the worst of both worlds.

So a genre tile **borrows the poster of the newest film in that genre**. That image already
exists and is cached; often it is the same file the Movies grid just drew. Nothing is
generated anywhere.

When the tab loads:

1. Check `ResolvedGenres`. If the launch prefetch resolved the list within the last ten
   minutes, return it and stop. This is the normal path.
2. Fetch every genre from `/Genres`, sorted by name. One page, no paging.
3. Fetch the 500 newest films and series with `fields: [.genres]`, then bucket them —
   newest-first means the first item carrying a genre *is* that genre's newest.
4. Ask directly for the stragglers. Any genre the sample didn't reach gets its own `limit=1`
   query, run in parallel. On this library that closes the gap completely (113/113 covered).
5. Store the result so the tab and the prefetch never duplicate each other's work.

`GenreLibraryElement` is a real type rather than a dressed-up `BaseItemDto`, and that matters:
it leaves `posterOverlay` and `posterContextMenu` at their `EmptyView` defaults, so a genre
tile cannot inherit the watched checkmark, progress bar, or context menu of the film whose
artwork it is wearing.

## Constraints that bite

Each of these cost a device round-trip to find. None are visible from the code alone.

### `/Persons` has no `startIndex` and no `sortBy`

The endpoint can only ever return page one. An infinite-scroll grid will re-request that same
page forever, because a full page coming back always reads as "there is more".

Handled with `hasNextPage = false` plus `guard pageState.pageOffset == 0 else { return [] }` —
the same idiom `UserViewLibrary` uses. Note `_refresh()` resets `hasNextPage` to `true`
regardless, so the guard is what actually terminates it, at the cost of one wasted request at
the bottom of the grid.

### Collections on this server are named after genres

A BoxSet carries the union of its members' genres, so an "Action" collection whose films also
carry Drama matches `genres=Drama`. With `boxSet` in `includeItemTypes`, opening Drama listed
every other genre alongside the films — a genre that opened into more genres.

It bit twice: once in the grid contents, once in artwork, where a single recent collection
could claim the poster slot for a dozen unrelated genres.

**Any future genre-, tag- or year-filtered screen must set `itemTypes` explicitly** rather than
inherit `BaseItemKind.supportedCases`.

### `/Persons` cannot filter by what a person appeared in

Television casts dwarf film casts, so an unfiltered Actors grid is mostly people from one or
two long-running shows. The endpoint filters by credit *role* (`personTypes`) and by a single
item (`appearsInItemID`), and offers nothing for "appeared in a film".

So `CreditedPeople` sweeps the items instead — the whole library at
`includeItemTypes: [.movie, .musicVideo, .video]` with `fields: [.people]` — and the grid keeps
only ids that sweep saw. Credits are matched on the same roles the library asked for: someone
who *directed* a film but only *acted* in television is television-only as far as this grid is
concerned.

Three things worth knowing before changing it:

- **It runs at launch**, from the same `MainTabView.onFirstAppear` as the genre poster prefetch,
  and for the same reason: the sweep is the entire film library with its casts attached, and run
  on tab open it is the slow part of opening Actors. `PeopleLibrary.Environment.actors` is
  defined once so the prefetch and the grid cannot drift — warming a different set than the grid
  reads is a silent miss that looks exactly like the prefetch not running.
- **After the first resolve, the grid never blocks again.** Past the ten minute lifetime a stale
  entry is still served as it stands and refreshed behind the reader, so a newly added film's
  actors appear a few minutes late rather than the tab stalling. Concurrent sweeps are deduped
  through an in-flight task, so opening Actors while the launch prefetch is still running waits
  on that one instead of starting a second.
- **It fails open.** An empty result set is treated as "no filter" rather than "no actors", and a
  failed refresh leaves the previous entry standing, so a request that fell over shows too many
  people rather than an empty grid.

### `MinimumFields` drags `mediaSources`

`ItemFields.MinimumFields` is `[.mediaSources, .parentID]`. Across 500 items that is every
stream, codec and container in the library, dwarfing everything else in the response. An item
id is all an image URL needs, so the sample asks for `[.genres]` alone.

### The Nuke cache key folds in `maxWidth`

`ImagePipeline.cacheKey(for:)` strips `maxWidth` from the URL and appends it to the hash.
Prefetching at a different size than the grid requests warms a slot the grid never reads, and
looks exactly like the prefetch not running.

The prefetch calls `imageSources(for: .portrait, size: .small)` — byte-for-byte the call
`PosterButton` makes. **Change the tile's display type or size and the prefetch must change
with it.**

### `ImagePrefetcher` cancels everything when it deinits

A locally-scoped prefetcher tears down the work it just started. It is held in a `static let`
for that reason.

### `Poster.transform` defaults to identity

`BaseItemDto` implements `transform(image:displayType:)` to apply
`.aspectRatio(contentMode: .fill)`. A new `Poster` conformer that doesn't gets the
`ImageBody == Image` default instead, which returns the image untouched — so off-shape artwork
stretches rather than crops. This is what made the first genre tiles look squished.

### `ItemLibrary` hands `parent.id` to the filter query

`FilterViewModel` calls `getQueryFiltersLegacy(parentID: parent?.id)`. Give the genre library a
parent carrying the genre's id and the tvOS filter bar comes up empty. The parent is built
name-only (`BaseItemDto(name:)`) and filtering is done by name string — which is also all
`ItemLibrary` supports, since it has no `genreIDs` branch.

## Where to build next

Ordered by how much groundwork already exists.

**A nicer person page.** *Deprioritized — the generic page is fine for now.* An actor gets
`ItemView` with the *simple* header; `Swiftfin tvOS/Views/ItemView/ItemView.swift` excludes
`.person` from the enhanced cinematic layout. If it is ever worth revisiting,
`ItemContentGroupProvider.randomBackdropItem` already fetches a random film featuring that
person for use as a backdrop, and it is currently unreachable for people.

**Search within Actors.** `PeopleLibrary` accepts a `query` that maps to `searchTerm`, but tvOS
has no search affordance — `PagingLibraryView`'s menu is behind `#if os(iOS)`. Since
`/Persons` returns everything in a single shot, filtering the already-loaded array client-side
is cheaper and needs no new requests.

**Shuffle All** is built — see [shuffle-all.md](shuffle-all.md). Long-pressing a genre or
actor tile plays everything under it in a random order.

**Anything genre-derived.** `ResolvedGenres` holds the full genre list with artwork attached. A
genre row on the home page, a "more in this genre" shelf, or a genre picker can read it without
paying for the resolution again. It has no invalidation hook beyond its ten-minute life — if
something needs to force a rebuild, that is the place to add it.

**Landscape genre tiles.** Already works with no code change: `GenreLibraryElement` forwards all
three image-source builders, so landscape tiles get the lent item's backdrop. Switching the
stored library style is enough, though the prefetch's display type would need to match.

**A latent bug worth fixing while you're here.**
`NavigationRoute.castAndCrew(people:itemID:)` computes a per-item route id and then constructs
the route with the literal string `"castAndCrew"`. `NavigationRoute` hashes and compares by id
alone, so two different cast lists collide. Nothing calls it right now, which is why it has not
surfaced.

## Deliberately not done

- **No genre collage artwork.** That is the mechanism that makes Collections slow. Borrowing an
  existing poster was the point.
- **Genres are not paged.** All 113 arrive in one request. Paging meant a fresh sample and a
  fresh round of lookups mid-scroll, which is precisely when it is felt.
- **Actors are not capped.** The whole list comes down at once because the endpoint offers no
  alternative. If it gets slow, a `limit` on the browse path is the lever.
- **The 500-item sample size is a guess** that happens to cover this library entirely. The
  straggler queries make it safe to lower rather than raise.

## Verifying on device

The Apple TV beats the simulator for anything focus- or timing-related.

```bash
xcodebuild -project Swiftfin.xcodeproj -scheme "Swiftfin tvOS" \
  -destination 'platform=tvOS,id=<device-id>' \
  -skipMacroValidation -derivedDataPath <scratch>/dd build

xcrun devicectl device install app --device <device-id> \
  "<scratch>/dd/Build/Products/Debug-appletvos/Swiftfin tvOS.app"

xcrun devicectl device process launch --device <device-id> \
  --terminate-existing --console com.spud0927.jellyfin-tvos
```

`--console` streams stdout, and `SwiftfinConsoleHandler` prints every `logger` call in DEBUG
builds. A temporary `Logger.swiftfin()` line in `prefetchPosters` is the fastest way to get
numbers off the device — that is how the 113-genre count and the ~1.6 s cold resolve were
measured.

Two standing constraints: never run a CLI-built **simulator** app, because signing differences
break keychain writes and manufacture phantom 401s; and no iOS SDK is installed on this
machine, so only the tvOS scheme compiles. Keep iOS paths behind `#if os(iOS)` rather than
deleting them, to keep upstream rebases cheap.

Checks worth running after any change here:

- Genres tab loads without pop-in a few seconds after a cold launch
- Every genre tile has artwork, and it looks like it belongs to that genre
- No watched checkmark, progress bar or context menu on a genre tile
- A genre opens to films and series only — no genre-named collections
- The Actors grid stops at the bottom rather than looping the same faces
