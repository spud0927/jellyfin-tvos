//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

struct PeopleLibrary: BaseItemKindLibrary {

    struct Environment: WithDefaultValue {
        var query: String?

        /// Restricts the library to these credits, e.g. `[.actor]`.
        /// Empty means every credited person.
        var personTypes: [PersonKind] = []

        static var `default`: Self {
            .init()
        }
    }

    /// `/Persons` takes no start index, so the server can only ever
    /// answer with the first page.
    let hasNextPage: Bool = false

    let environment: Environment?
    let libraryItemTypes: [BaseItemKind] = [.person]
    let parent: TitledLibraryParent

    init(
        environment: Environment = .default,
        parent: TitledLibraryParent = .init(displayTitle: L10n.people, id: "people")
    ) {
        self.environment = environment
        self.parent = parent
    }

    func retrievePage(
        environment: Environment,
        pageState: LibraryPageState
    ) async throws -> [BaseItemDto] {

        // Answering later pages with nothing stops the pager. Without this the
        // grid would re-request page one every time it reached the bottom, since
        // a full page back always reads as "there is more".
        guard pageState.pageOffset == 0 else { return [] }

        var parameters = Paths.GetPersonsParameters()
        parameters.enableImageTypes = [.primary]
        parameters.imageTypeLimit = 1
        parameters.searchTerm = environment.query

        if environment.personTypes.isNotEmpty {
            parameters.personTypes = environment.personTypes.map(\.rawValue)
        }

        // A search row only ever shows a handful, but browsing wants the whole
        // list - there is no second page to fall back on.
        if !environment.query.isNilOrEmpty {
            parameters.limit = pageState.pageSize
        }

        let request = Paths.getPersons(parameters: parameters)
        let response = try await pageState.userSession.client.send(request)

        return response.value.items ?? []
    }
}
