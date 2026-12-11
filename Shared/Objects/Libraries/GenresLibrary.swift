//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import Nuke
import SwiftUI

struct GenresLibrary: PagingLibrary {

    /// How many recent items to draw genre artwork from. Large enough that
    /// every genre in a normal library is represented, small enough to stay
    /// one quick request.
    private static let posterSampleSize = 500

    /// What may lend a genre its artwork. Only the types that actually own a
    /// portrait poster: a collection carries every genre its films do, so one
    /// recent set would speak for a dozen unrelated genres, and videos and
    /// music videos have no portrait image to give at all.
    private static let posterSourceItemTypes: [BaseItemKind] = [
        .movie,
        .series,
    ]

    /// A library has a few dozen genres, not thousands, and each page costs a
    /// fresh sample and a round of lookups - paid while scrolling, which is
    /// exactly when it shows. Fetch the lot once instead.
    let hasNextPage: Bool = false

    let parent: TitledLibraryParent = .init(displayTitle: L10n.genres, id: "genres")

    func retrievePage(
        environment: Empty,
        pageState: LibraryPageState
    ) async throws -> [GenreLibraryElement] {
        guard pageState.pageOffset == 0 else { return [] }

        if let resolved = ResolvedGenres.current {
            return resolved
        }

        var parameters = Paths.GetGenresParameters()
        parameters.includeItemTypes = BaseItemKind.supportedCases
        parameters.userID = pageState.userSession.user.id
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]

        let request = Paths.getGenres(parameters: parameters)
        let response = try await pageState.userSession.client.send(request)
        let genres = response.value.items ?? []

        let elements = await resolvingPosterItems(
            for: genres,
            userSession: pageState.userSession
        )

        ResolvedGenres.store(elements)

        return elements
    }

    /// Genres carry no artwork of their own - Jellyfin never generates any - so each
    /// tile borrows the poster of the newest item in that genre. Those images already
    /// exist and are cached, unlike a box set collage which the server builds on demand.
    ///
    /// One pass over the newest items, bucketed here, rather than a request per genre:
    /// a page of genres would otherwise cost fifty round trips before anything drew.
    /// The sample is ordered newest first, so the first item carrying a genre is that
    /// genre's newest. A genre whose newest item falls outside the sample keeps the
    /// plain card it has always had.
    private func resolvingPosterItems(
        for genres: [BaseItemDto],
        userSession: UserSession
    ) async -> [GenreLibraryElement] {
        let sample = await (try? recentItems(userSession: userSession)) ?? []

        var posterItems: [String: BaseItemDto] = [:]

        for item in sample {
            for genre in item.genres ?? [] where posterItems[genre] == nil {
                posterItems[genre] = item
            }
        }

        // Whatever the sample reached back far enough to cover is settled. A genre
        // whose newest film is older than that needs asking after directly, so pick
        // up the stragglers rather than leave them bare.
        let missing = genres.filter { genre in
            genre.name.map { posterItems[$0] == nil } ?? false
        }

        let lookups = await newestItems(inGenres: missing, userSession: userSession)

        for (name, item) in lookups.found {
            posterItems[name] = item
        }

        // The genre list counts every item type, so it also carries genres no film or
        // show holds: ones left only on episodes or box sets, and orphans left behind
        // when an item's genres are rewritten. Those open onto an empty grid with a
        // blank tile, so drop them - but only on a confirmed empty answer, never on a
        // failed lookup.
        return genres
            .filter { genre in
                genre.name.map { !lookups.empty.contains($0) } ?? true
            }
            .map { genre in
                GenreLibraryElement(
                    genre: genre,
                    posterItem: genre.name.flatMap { posterItems[$0] }
                )
            }
    }

    private func newestItems(
        inGenres genres: [BaseItemDto],
        userSession: UserSession
    ) async -> (found: [String: BaseItemDto], empty: Set<String>) {
        guard genres.isNotEmpty else { return ([:], []) }

        // Outer nil: the lookup failed. Inner nil: the server answered, and nothing matched.
        return await withTaskGroup(of: (String, BaseItemDto??).self) { group in
            for genre in genres {
                guard let name = genre.name else { continue }

                // Not `try?`: it flattens the optional and would read a failure as empty.
                group.addTask {
                    do {
                        let item = try await newestItem(inGenre: name, userSession: userSession)
                        return (name, .some(item))
                    } catch {
                        return (name, .none)
                    }
                }
            }

            var found: [String: BaseItemDto] = [:]
            var empty: Set<String> = []

            for await (name, result) in group {
                switch result {
                case let .some(.some(item)):
                    found[name] = item
                case .some(.none):
                    empty.insert(name)
                case .none:
                    break
                }
            }

            return (found, empty)
        }
    }

    private func newestItem(
        inGenre name: String,
        userSession: UserSession
    ) async throws -> BaseItemDto? {
        var parameters = Paths.GetItemsParameters()
        parameters.genres = [name]
        parameters.includeItemTypes = Self.posterSourceItemTypes
        parameters.isRecursive = true
        parameters.limit = 1
        parameters.sortBy = [.dateCreated]
        parameters.sortOrder = [.descending]
        parameters.userID = userSession.user.id

        let request = Paths.getItems(parameters: parameters)
        let response = try await userSession.client.send(request)

        return response.value.items?.first
    }

    /// Warms the poster cache for the first page of genres.
    ///
    /// The tile artwork is borrowed from other items, so nothing about a genre is
    /// on screen until those images arrive - names land immediately and the cards
    /// fill in behind them. Fetching at launch means the tab is already drawn by
    /// the time it is opened, and the poster cache is on disk, so it survives the
    /// next launch too.
    ///
    /// Sizes come from the same call the grid makes: the cache key folds in
    /// `maxWidth`, so a different size would warm a slot the grid never reads.
    @MainActor
    static func prefetchPosters(userSession: UserSession) async {
        let pageState = LibraryPageState(
            pageOffset: 0,
            pageSize: 0,
            userSession: userSession
        )

        guard let elements = try? await GenresLibrary().retrievePage(
            environment: .init(),
            pageState: pageState
        ) else { return }

        let requests = elements
            .flatMap { $0.imageSources(for: .portrait, size: .small) }
            .compactMap(\.url)
            .map { ImageRequest(url: $0) }

        guard requests.isNotEmpty else { return }

        prefetcher.startPrefetching(with: requests)
    }

    /// Held on to because `ImagePrefetcher` cancels everything outstanding when it
    /// deinits - a local one would tear down the work it just started.
    private static let prefetcher: ImagePrefetcher = {
        let prefetcher = ImagePrefetcher(pipeline: .Swiftfin.posters)
        prefetcher.priority = .low
        return prefetcher
    }()

    private func recentItems(userSession: UserSession) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters()
        // Genres and nothing else. `MinimumFields` would drag `mediaSources` -
        // every stream, codec and container - across five hundred items, which
        // dwarfs the rest of the response. An item id is all an image URL needs.
        parameters.fields = [.genres]
        parameters.includeItemTypes = Self.posterSourceItemTypes
        parameters.isRecursive = true
        parameters.limit = Self.posterSampleSize
        parameters.sortBy = [.dateCreated]
        parameters.sortOrder = [.descending]
        parameters.userID = userSession.user.id

        let request = Paths.getItems(parameters: parameters)
        let response = try await userSession.client.send(request)

        return response.value.items ?? []
    }
}

/// The resolved genre list, shared between the launch prefetch and the tab so
/// opening it does not repeat the work just done for it.
///
/// Genres and the newest title in each move slowly, so a short life keeps new
/// media surfacing without paying for the lookup on every visit.
@MainActor
private enum ResolvedGenres {

    private static let lifetime: TimeInterval = 600

    private static var elements: [GenreLibraryElement] = []
    private static var resolvedAt: Date?

    static var current: [GenreLibraryElement]? {
        guard let resolvedAt,
              elements.isNotEmpty,
              Date.now.timeIntervalSince(resolvedAt) < lifetime
        else { return nil }

        return elements
    }

    static func store(_ elements: [GenreLibraryElement]) {
        self.elements = elements
        resolvedAt = .now
    }
}

/// A genre paired with the item whose artwork stands in for it.
///
/// Kept distinct from a plain `BaseItemDto` so the borrowed artwork stays artwork:
/// the tile must not pick up the lent item's watched state, favorite mark or
/// context menu, and selecting it has to open the genre rather than that item.
struct GenreLibraryElement: Displayable, Hashable, Identifiable, LibraryElement, Poster {

    typealias Environment = BaseItemDto.Environment

    let genre: BaseItemDto
    let posterItem: BaseItemDto?

    /// What a genre opens into. Collections are left out on purpose: a set named
    /// after a genre carries every genre its films do, so opening "Drama" listed
    /// "Action", "Comedy" and the rest in among the films - a genre leading to
    /// more genres.
    private static let openedItemTypes: [BaseItemKind] = [
        .movie,
        .musicVideo,
        .series,
        .video,
    ]

    static var supportedLibraryStyleOptions: LibraryStyleOptions {
        BaseItemKind.libraryStyleOptions(for: [.genre])
    }

    var displayTitle: String {
        genre.displayTitle
    }

    var id: String {
        genre.id ?? genre.displayTitle
    }

    var preferredPosterDisplayType: PosterDisplayType {
        .portrait
    }

    var systemImage: String {
        "theatermasks"
    }

    // Forwarding the three source builders rather than `imageSources(for:size:)`
    // keeps the default sizing and quality behavior, and gets the lent item's
    // primary image for portrait tiles and its backdrop for landscape ones.

    func portraitImageSources(environment: Environment) -> [ImageSource] {
        posterItem?.portraitImageSources(environment: environment) ?? []
    }

    func landscapeImageSources(environment: Environment) -> [ImageSource] {
        posterItem?.landscapeImageSources(environment: environment) ?? []
    }

    func squareImageSources(environment: Environment) -> [ImageSource] {
        posterItem?.squareImageSources(environment: environment) ?? []
    }

    /// Lent artwork is often the wrong shape for the tile - a landscape still
    /// standing in for a portrait poster. Fill and let the frame crop it, the
    /// same treatment `BaseItemDto` gives its own off-shape images. Without this
    /// the default identity transform stretches them.
    @ViewBuilder
    func transform(image: Image, displayType: PosterDisplayType) -> some View {
        image
            .aspectRatio(contentMode: .fill)
    }

    @ViewBuilder
    var posterLabel: some View {
        Text(displayTitle)
            .font(.footnote)
            .foregroundColor(.primary)
            .accessibilityLabel(displayTitle)
            .lineLimit(1, reservesSpace: true)
    }

    /// Built from the genre, never from `posterItem`. The artwork is on loan; its
    /// owner's menu is not, or long-pressing Drama would offer to mark some
    /// unrelated film as watched.
    @ViewBuilder
    var posterContextMenu: some View {
        if let genreID = genre.id {
            ShuffleAllButton(
                source: .genre(id: genreID),
                displayTitle: displayTitle
            )
        }
    }

    func libraryDidSelectElement(
        router: Router.Wrapper,
        in namespace: Namespace.ID
    ) {
        // Filtering is by name: `ItemLibrary` has no genre id branch, and a genre id
        // as the parent would leave the filter bar with nothing to offer.
        router.route(
            to: .library(
                library: ItemLibrary(
                    parent: BaseItemDto(name: displayTitle),
                    filters: ItemFilterCollection(
                        genres: [ItemGenre(stringLiteral: displayTitle)],
                        itemTypes: Self.openedItemTypes
                    )
                )
            ),
            in: namespace
        )
    }

    @ViewBuilder
    func makeBody(
        libraryStyle: LibraryStyle,
        action: (() -> Void)?
    ) -> some View {
        GenreLibraryGridElement(
            element: self,
            libraryStyle: libraryStyle
        )
    }
}

private struct GenreLibraryGridElement: View {

    @Namespace
    private var namespace

    @Router
    private var router

    let element: GenreLibraryElement
    let libraryStyle: LibraryStyle

    var body: some View {
        PosterButton(
            item: element,
            displayType: element.resolvedLibraryStyle(libraryStyle).posterDisplayType
        ) { namespace in
            element.libraryDidSelectElement(router: router, in: namespace)
        }
    }
}
