//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import FactoryKit
import JellyfinAPI
import Logging
import SwiftUI

/// Plays everything a container holds, in a random order.
///
/// Built for a context menu, which is why it is a bare `Button` with no styling of
/// its own - it inherits whatever menu it is placed in.
struct ShuffleAllButton: View {

    @Router
    private var router

    let source: ShuffleSource
    let displayTitle: String

    var body: some View {
        Button(L10n.shuffleAll, systemImage: "shuffle") {
            Task {
                await shuffle()
            }
        }
    }

    /// The list has to be in hand before the player can open: the route needs a
    /// first item to start on, and the queue needs the rest. One request, so the
    /// pause between pressing and the player appearing is short - but it is not
    /// nothing, and there is nowhere in a context menu to show that it is working.
    private func shuffle() async {
        let logger = Logger.swiftfin()

        guard let userSession = Container.shared.currentUserSession() else {
            logger.error("Shuffle without a user session")
            return
        }

        let items: [BaseItemDto]

        do {
            items = try await source.resolve(userSession: userSession)
        } catch {
            logger.error("Could not resolve shuffle: \(error.localizedDescription)")
            return
        }

        guard let first = items.first else {
            logger.warning("Nothing to shuffle for \(displayTitle)")
            return
        }

        let queue = ShuffleMediaPlayerQueue(
            items: items,
            displayTitle: displayTitle
        )

        // Routed through a provider rather than `videoPlayer(item:)` so the first
        // entry starts from zero like every other one, instead of resuming.
        let provider = MediaPlayerItemProvider(item: first) { item in
            try await MediaPlayerItem.build(for: item) {
                $0.userData?.playbackPositionTicks = .zero
            }
        }

        router.route(to: .videoPlayer(provider: provider, queue: queue))
    }
}
