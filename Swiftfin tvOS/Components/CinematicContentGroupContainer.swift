//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

struct CinematicContentGroupContainer<Content: View>: View {

    @Environment(\.frameForParentView)
    private var frameForParentView

    private let bottomInset: CGFloat
    private let content: Content

    /// - Parameter bottomInset: Height given up below the content, hinting that rows
    ///   follow. Do not push the content any lower than this allows: content that renders
    ///   below the viewport's bottom edge makes the tvOS focus engine scroll to reveal it,
    ///   and any scroll collapses the tab bar. Rendering it lower with an offset fails the
    ///   same way — the trigger is where the content draws, not how tall the group is. To
    ///   free up backdrop space, shrink the content instead; the group is bottom-aligned,
    ///   so that lowers its top while leaving its bottom edge alone.
    init(
        bottomInset: CGFloat = 75,
        @ViewBuilder content: () -> Content
    ) {
        self.bottomInset = bottomInset
        self.content = content()
    }

    private var resolvedHeight: CGFloat {
        let parentHeight = frameForParentView[.scrollView, default: .zero].frame.height

        return max(parentHeight - bottomInset, 0)
    }

    var body: some View {
        content
            .frame(height: resolvedHeight, alignment: .bottomLeading)
            .frame(maxWidth: .infinity)
    }
}
