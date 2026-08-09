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

        /// The Actors tab's filter.
        ///
        /// Defined once because the launch prefetch and the grid have to agree:
        /// warming a different set than the grid reads is a silent miss that
        /// looks exactly like the prefetch not running.
        static var actors: Self {
            .init(
                personTypes: [.actor],
                // Anyone whose only acting credits are television is left out.
                // Everything that isn't a series counts, so a film-only or
                // video-only actor still appears.
                appearsInItemTypes: [.movie, .musicVideo, .video]
            )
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

    /// Warms the credit sweep the Actors grid filters against.
    ///
    /// The sweep is the whole film library with its casts attached — far too
    /// much to run while someone is waiting on a grid. Done at launch it is
    /// finished long before the tab is opened, and the grid then costs the one
    /// `/Persons` request it would have cost anyway.
    ///
    /// Low priority on purpose: nothing is blocked on it, and it should not
    /// compete with the home page it launches behind.
    @MainActor
    static func prefetchCredits(
        environment: Environment = .actors,
        userSession: UserSession
    ) {
        guard environment.appearsInItemTypes.isNotEmpty else { return }

        CreditedPeople.warm(
            inItemTypes: environment.appearsInItemTypes,
            asPersonTypes: environment.personTypes,
            userSession: userSession
        )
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
/// too much to run while someone is waiting on a grid. It is started at launch
/// by `PeopleLibrary.prefetchCredits` and only ever waited on if that hasn't
/// finished — or didn't happen.
///
/// Once anything has been resolved the grid never blocks again: a stale entry
/// is served as it stands and refreshed behind the reader. Casts don't change
/// between two visits to a grid, and a newly added film showing its actors a
/// few minutes late is a far better trade than a grid that stalls.
@MainActor
private enum CreditedPeople {

    /// After this an entry is still served, but a refresh is started behind it.
    private static let lifetime: TimeInterval = 600

    private static var cache: [Key: (ids: Set<String>, resolvedAt: Date)] = [:]

    /// Sweeps already running, so a tab opened while the launch prefetch is
    /// still going waits on that one rather than starting a second.
    private static var inFlight: [Key: Task<Set<String>, Never>] = [:]

    private struct Key: Hashable {
        let itemTypes: [BaseItemKind]
        let personTypes: [PersonKind]
    }

    static func warm(
        inItemTypes itemTypes: [BaseItemKind],
        asPersonTypes personTypes: [PersonKind],
        userSession: UserSession
    ) {
        let key = Key(itemTypes: itemTypes, personTypes: personTypes)

        guard cache[key] == nil else { return }

        _ = sweep(for: key, userSession: userSession)
    }

    static func ids(
        inItemTypes itemTypes: [BaseItemKind],
        asPersonTypes personTypes: [PersonKind],
        userSession: UserSession
    ) async -> Set<String> {
        let key = Key(itemTypes: itemTypes, personTypes: personTypes)

        if let cached = cache[key] {
            if Date.now.timeIntervalSince(cached.resolvedAt) >= lifetime {
                _ = sweep(for: key, userSession: userSession)
            }

            return cached.ids
        }

        return await sweep(for: key, userSession: userSession).value
    }

    /// The running sweep for `key`, starting one if there isn't one.
    private static func sweep(
        for key: Key,
        userSession: UserSession
    ) -> Task<Set<String>, Never> {
        if let existing = inFlight[key] {
            return existing
        }

        // Low priority because the launch prefetch has nothing waiting on it.
        // A grid that ends up awaiting this escalates it on its own.
        let task = Task(priority: .utility) { @MainActor in
            defer { inFlight[key] = nil }

            guard let ids = try? await fetchIDs(
                inItemTypes: key.itemTypes,
                asPersonTypes: key.personTypes,
                userSession: userSession
            ) else {
                // Leave any previous entry standing rather than caching a
                // failure — a stale answer beats an empty grid.
                return cache[key]?.ids ?? []
            }

            cache[key] = (ids, .now)

            return ids
        }

        inFlight[key] = task

        return task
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
