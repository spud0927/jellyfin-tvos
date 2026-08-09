//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

/// Where a shuffle draws its items from.
///
/// Two shapes of container end up here. A series, box set or library *holds* its
/// contents, so a parent id finds them. A genre, person or studio holds nothing -
/// they are attributes hung off items - so they resolve through a filter instead.
/// Both arrive at the same query, which is the point of the type.
enum ShuffleSource: Hashable {

    /// Everything beneath a parent: a series, season, box set, folder or library.
    case children(parentID: String)

    case genre(id: String)
    case person(id: String)
    case studio(id: String)

    /// The most items a single shuffle draws from.
    ///
    /// The running order has to be materialized somewhere, and the server will not
    /// hold one on our behalf, so the whole list comes down at once. The same
    /// ceiling the Android client uses.
    private static let itemLimit = 150

    /// What can actually be played. Nested containers are excluded rather than
    /// walked: `isRecursive` already flattens them, and a box set among the results
    /// would be an entry the player cannot open.
    private static let itemTypes: [BaseItemKind] = [
        .episode,
        .movie,
        .musicVideo,
        .video,
    ]

    /// A fresh draw. `.random` is resolved server side per request, so the same
    /// genre opened twice gives two different running orders - which is what
    /// separates a shuffle from a stored playlist.
    private func parameters(userID: String?) -> Paths.GetItemsParameters {
        var parameters = Paths.GetItemsParameters()
        parameters.enableUserData = true
        parameters.includeItemTypes = Self.itemTypes
        parameters.isMissing = false
        parameters.isRecursive = true
        parameters.limit = Self.itemLimit
        parameters.sortBy = [.random]
        parameters.userID = userID

        switch self {
        case let .children(parentID):
            parameters.parentID = parentID
        case let .genre(id):
            parameters.genreIDs = [id]
        case let .person(id):
            parameters.personIDs = [id]
        case let .studio(id):
            parameters.studioIDs = [id]
        }

        return parameters
    }

    /// Items are returned lightly populated: `MediaPlayerItem.build` re-fetches
    /// whatever it plays through `getFullItem`, so asking for media sources here
    /// would buy a hundred and fifty items' worth of stream and codec detail that
    /// is thrown away.
    func resolve(userSession: UserSession) async throws -> [BaseItemDto] {
        let request = Paths.getItems(parameters: parameters(userID: userSession.user.id))
        let response = try await userSession.client.send(request)

        return response.value.items ?? []
    }
}
