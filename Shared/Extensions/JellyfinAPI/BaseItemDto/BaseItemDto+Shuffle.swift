//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

extension BaseItemDto {

    /// Where a shuffle of this item would draw from, or `nil` if it stands for
    /// nothing but itself.
    ///
    /// A movie is not shuffleable: there is one thing to play and shuffling it
    /// means nothing. Everything that gathers items is - whether it contains them
    /// (`series`, `boxSet`) or merely describes them (`genre`, `person`).
    ///
    /// `person` matters more than it looks: `BaseItemDto(person:)` is what
    /// `BaseItemPerson` forwards its poster behavior through, so covering it here
    /// is what puts shuffle on a cast and crew row without touching that view.
    var shuffleSource: ShuffleSource? {
        guard let id else { return nil }

        return switch type {
        case .boxSet, .collectionFolder, .folder, .playlist, .season, .series, .userView:
            .children(parentID: id)
        case .genre:
            .genre(id: id)
        case .person:
            .person(id: id)
        case .studio:
            .studio(id: id)
        default:
            nil
        }
    }

    var canShuffle: Bool {
        shuffleSource != nil
    }
}
