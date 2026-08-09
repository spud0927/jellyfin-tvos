//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

extension BaseItemDto {

    /// Whether selecting this item starts playback instead of opening its detail view.
    ///
    /// Only leaf items that play on their own qualify. Series, collections and folders
    /// have somewhere to navigate to, so selecting them still does.
    var selectionStartsPlayback: Bool {
        guard isPlayable else { return false }

        return switch type {
        case .episode, .movie:
            true
        default:
            false
        }
    }

    /// Route straight to the player, resuming from the stored playback position.
    ///
    /// The full item and its media source are resolved inside `MediaPlayerItem.build`,
    /// so nothing has to be fetched before routing and the player's own loading state
    /// covers the work. Selection stays immediate.
    @MainActor
    func play(router: Router.Wrapper) {
        let queue: (any MediaPlayerQueue)? = if type == .episode {
            EpisodeMediaPlayerQueue(episode: self)
        } else {
            nil
        }

        router.route(to: .videoPlayer(item: self, queue: queue))
    }

    /// Select this item: play it if it plays, otherwise open it.
    @MainActor
    func didSelect(router: Router.Wrapper, in namespace: Namespace.ID) {
        if selectionStartsPlayback {
            play(router: router)
        } else {
            router.route(to: .item(item: self), in: namespace)
        }
    }
}
