//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI

/// A skip offered to the viewer during playback, shown as a pill in the
/// bottom corner and taken by pressing select or play.
///
/// Only intros. Advancing to the next episode used to be offered here too,
/// during the credits, but a bare "Next Episode" pill gave no idea what was
/// coming — so that moved onto `UpNextCard`, which already had the artwork and
/// the title, and now carries the action alongside them.
enum VideoPlayerSkipAction: Equatable {

    /// Inside an intro the server has tagged. Seeks to the end of it.
    case skipIntro(to: Duration)

    var displayTitle: String {
        switch self {
        case .skipIntro:
            L10n.skipIntro
        }
    }

    var systemImage: String {
        switch self {
        case .skipIntro:
            "forward.fill"
        }
    }
}

extension VideoPlayerSkipAction {

    /// Decides which skip, if any, applies at a given point in playback.
    ///
    /// Kept free of view state so the windows can be tested directly.
    static func resolve(
        at seconds: Duration,
        segments: [MediaSegmentDto]
    ) -> VideoPlayerSkipAction? {

        guard let intro = segments.first(where: { $0.type == .intro && $0.contains(seconds) }),
              let end = intro.endSeconds
        else { return nil }

        return .skipIntro(to: end)
    }
}
