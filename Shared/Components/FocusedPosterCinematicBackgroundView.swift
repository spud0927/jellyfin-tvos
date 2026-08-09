//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

#if os(tvOS)
import Defaults
import SwiftUI

struct FocusedPosterCinematicBackgroundView: View {

    /// This backdrop is blurred, so request it at a fraction of the screen size: the same
    /// 16:9 crop as the full-size backdrop, at a quarter of the pixels to decode.
    private static var environment: AnyPoster.Environment {
        .cinematicBackdrop(
            width: CinematicBackdropLayout.width / 2,
            height: CinematicBackdropLayout.height / 2
        )
    }

    @Default(.Customization.Library.cinematicBackground)
    private var isCinematicBackgroundEnabled

    @FocusedValue(\.focusedPoster)
    private var focusedPoster

    var body: some View {
        if isCinematicBackgroundEnabled {
            FadeContentTransitionView(
                item: focusedPoster,
                debounce: 0.5
            ) { item in
                ImageView(item?.landscapeImageSources(environment: Self.environment) ?? [])
                    .failure {
                        EmptyView()
                    }
                    .aspectRatio(contentMode: .fill)
            }
            .blurred()
            .ignoresSafeArea()
        }
    }
}
#endif
