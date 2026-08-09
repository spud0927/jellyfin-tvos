//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

struct ContentGroupVStack: View {

    let groups: [any ContentGroup]
    var focusedGroupID: FocusState<String?>.Binding?

    /// tvOS used to space groups 60pt apart. That gap is the only slack between the
    /// cinematic row and the row peeking below it, so it was narrowed to buy the
    /// cinematic row room to sit lower without eating into the peek.
    private var spacing: CGFloat {
        20
    }

    @ViewBuilder
    private func makeGroupBody(_ group: some ContentGroup) -> some View {
        group.body(with: group.viewModel)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(groups, id: \.id) { group in
                makeGroupBody(group)
                    .eraseToAnyView()
                    .ifLet(focusedGroupID) { view, binding in
                        view
                            .focused(binding, equals: group.id)
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
