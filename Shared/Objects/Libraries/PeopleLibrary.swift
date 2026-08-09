//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI

struct PeopleLibrary: BaseItemKindLibrary {

    struct Environment: WithDefaultValue {
        var query: String?

        /// Restricts the library to these credits, e.g. `[.actor]`.
        /// Empty means every credited person.
        var personTypes: [PersonKind] = []

        /// Keeps only people credited in at least one item of these types.
        /// Empty means no restriction.
        ///
        /// Naming what should be kept rather than what should be dropped: a
        /// person is reachable through any number of item kinds, and only the
        /// ones asked for can be checked.
        var appearsInItemTypes: [BaseItemKind] = []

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
        let people = response.value.items ?? []

        guard environment.appearsInItemTypes.isNotEmpty else { return people }

        let credited = await CreditedPeople.ids(
            inItemTypes: environment.appearsInItemTypes,
            asPersonTypes: environment.personTypes,
            userSession: pageState.userSession
        )

        // A person the sweep never saw is one whose only credits are in item
        // types that weren't asked for. Failing open on an empty set: a request
        // that fell over should show too many actors rather than none.
        guard credited.isNotEmpty else { return people }

        return people.filter { $0.id.map(credited.contains) ?? false }
    }
}

/// Who is credited in which kinds of item.
///
/// `/Persons` cannot answer this. It filters by credit *role* through
/// `personTypes`, and by a single item through `appearsInItemID`, but there is
/// nothing for "appeared in a film" — so the only way to know is to sweep the
/// items and read the credits off them.
///
/// That sweep is the whole movie library with its cast attached, which is far
/// too much to pay for on every visit to a tab that is otherwise one request.
/// Cached for the same ten minutes `ResolvedGenres` uses, and for the same
/// reason: casts do not change between two visits to a grid.
@MainActor
private enum CreditedPeople {

    private static let lifetime: TimeInterval = 600

    private static var cache: [Key: (ids: Set<String>, resolvedAt: Date)] = [:]

    private struct Key: Hashable {
        let itemTypes: [BaseItemKind]
        let personTypes: [PersonKind]
    }

    static func ids(
        inItemTypes itemTypes: [BaseItemKind],
        asPersonTypes personTypes: [PersonKind],
        userSession: UserSession
    ) async -> Set<String> {
        let key = Key(itemTypes: itemTypes, personTypes: personTypes)

        if let cached = cache[key],
           Date.now.timeIntervalSince(cached.resolvedAt) < lifetime
        {
            return cached.ids
        }

        guard let ids = try? await fetchIDs(
            inItemTypes: itemTypes,
            asPersonTypes: personTypes,
            userSession: userSession
        ) else { return [] }

        cache[key] = (ids, .now)

        return ids
    }

    private static func fetchIDs(
        inItemTypes itemTypes: [BaseItemKind],
        asPersonTypes personTypes: [PersonKind],
        userSession: UserSession
    ) async throws -> Set<String> {
        var parameters = Paths.GetItemsParameters()
        // Credits and nothing else. `MinimumFields` would drag `mediaSources`
        // across the whole library, and the cast list is already the heavy part
        // of this response.
        parameters.fields = [.people]
        parameters.includeItemTypes = itemTypes
        parameters.isRecursive = true
        parameters.userID = userSession.user.id

        let request = Paths.getItems(parameters: parameters)
        let response = try await userSession.client.send(request)

        // Matched on the same credit roles the library asked for. Someone who
        // directed a film but only *acted* in television is television-only as
        // far as an Actors grid is concerned.
        return Set(
            (response.value.items ?? [])
                .flatMap { $0.people ?? [] }
                .filter { person in
                    guard personTypes.isNotEmpty else { return true }
                    return person.type.map(personTypes.contains) ?? false
                }
                .compactMap(\.id)
        )
    }
}
