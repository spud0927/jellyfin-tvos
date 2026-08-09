//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import FactoryKit
import Foundation
import JellyfinAPI

struct DefaultContentGroupProvider: ContentGroupProvider {

    @Injected(\.currentUserSession)
    var userSession: UserSession?

    let displayTitle: String = L10n.home
    let id: String = "default-content-group-provider"

    /// The library that gets a randomized row, reshuffled on every visit to the home page.
    private static let randomRowLibraryName = "Stuff"

    /// tvOS home rows show four cards: for landscape posters `medium` only widens the cards,
    /// dropping the row from five columns to four. It requests the same image width as `small`.
    private static var homeRowPosterSize: PosterDisplayType.Size {
        #if os(tvOS)
        .medium
        #else
        .small
        #endif
    }

    /// Libraries that get a "Latest in ..." row.
    ///
    /// tvOS omits tv shows: series are reached from their own tab, and the row duplicated
    /// what the cinematic selection at the top of the page was already surfacing.
    private static var latestInLibraryCollectionTypes: [CollectionType] {
        #if os(tvOS)
        [
            .homevideos,
            .movies,
            .musicvideos,
        ]
        #else
        [
            .homevideos,
            .movies,
            .musicvideos,
            .tvshows,
        ]
        #endif
    }

    func makeGroups(environment: Empty) async throws -> [any ContentGroup] {
        guard let userSession else { return [] }
        let parameters = Paths.GetUserViewsParameters(userID: userSession.user.id)
        let userViewsPath = Paths.getUserViews(parameters: parameters)
        let userViews = try await userSession.client.send(userViewsPath)
        let excludedLibraryIDs = userSession.user.data.configuration?.latestItemsExcludes ?? []

        let resolvedUserViews = (userViews.value.items ?? []).subtracting(excludedLibraryIDs, using: \.id)
            .intersecting(
                Self.latestInLibraryCollectionTypes,
                using: \.collectionType
            )

        return _makeGroups(userViews: resolvedUserViews)
    }

    @ContentGroupBuilder
    private func _makeGroups(userViews: [BaseItemDto]) -> [any ContentGroup] {

        // tvOS shows only the cinematic selection above the "Latest in ..." rows. The
        // recently added library is still built because the selection falls back to it
        // when nothing is in progress, it just no longer gets a row of its own.
        #if os(tvOS)
        CinematicSelectionContentGroup(
            resumeLibrary: ResumeItemsLibrary(mediaTypes: [.video]),
            recentlyAddedLibrary: RecentlyAddedLibrary()
        )
        #else
        PosterGroup(
            library: ResumeItemsLibrary(mediaTypes: [.video]),
            posterDisplayType: .landscape,
            posterSize: .medium,
            _viewContext: .isInResume
        )

        PosterGroup(
            library: NextUpLibrary()
        )

        if Defaults[.Customization.Home.showRecentlyAdded] {
            PosterGroup(
                library: ItemLibrary(
                    parent: BaseItemDto(name: L10n.recentlyAdded),
                    filters: .init(
                        itemTypes: [.movie, .series],
                        sortBy: [.dateCreated],
                        sortOrder: [.descending]
                    )
                )
            )
        }
        #endif

        userViews.flatMap { library -> [any ContentGroup] in
            var groups: [any ContentGroup] = [
                PosterGroup(
                    library: LatestInLibrary(library: library),
                    posterDisplayType: .landscape,
                    posterSize: Self.homeRowPosterSize
                ),
            ]

            #if os(tvOS)
            // The randomized row sits directly below its library's "Latest ..." row.
            if library.name?.localizedCaseInsensitiveCompare(Self.randomRowLibraryName) == .orderedSame {
                groups.append(
                    PosterGroup(
                        id: "random-\(library.id ?? Self.randomRowLibraryName)",
                        library: RandomInLibrary(library: library),
                        posterDisplayType: .landscape,
                        posterSize: Self.homeRowPosterSize,
                        refreshOnReappear: true
                    )
                )
            }
            #endif

            return groups
        }
    }
}
