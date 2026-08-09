//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

struct RandomInLibrary: BaseItemKindLibrary {

    let libraryItemTypes: [BaseItemKind] = [.movie, .series]
    let parent: TitledLibraryParent

    /// Random sort makes paging incoherent: a second page reshuffles
    /// server side and repeats what the first page already showed.
    var hasNextPage: Bool {
        false
    }

    init(library: BaseItemDto) {
        self.parent = .init(
            displayTitle: L10n.randomWithString(library.displayTitle),
            id: library.id
        )
    }

    func retrievePage(
        environment: Empty,
        pageState: LibraryPageState
    ) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters()
        parameters.enableUserData = true
        parameters.fields = .MinimumFields
        parameters.includeItemTypes = libraryItemTypes
        parameters.isRecursive = true
        parameters.limit = pageState.pageSize
        parameters.parentID = parent.id
        parameters.sortBy = [.random]
        parameters.userID = pageState.userSession.user.id

        let request = Paths.getItems(parameters: parameters)
        let response = try await pageState.userSession.client.send(request)

        return response.value.items ?? []
    }
}
