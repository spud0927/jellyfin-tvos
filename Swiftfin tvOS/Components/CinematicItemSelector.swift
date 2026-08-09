//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

/// Backdrops are requested at a fixed size rather than the measured frame so that every
/// item resolves to the same URL for the whole session: the frame is the tvOS screen in
/// practice, and a stable URL keeps the image cache warm instead of refetching whenever
/// layout reports a slightly different size.
enum CinematicBackdropLayout {

    static let width: CGFloat = 1920
    static let height: CGFloat = 1080

    static var size: CGSize {
        CGSize(width: width, height: height)
    }

    static var environment: AnyPoster.Environment {
        .cinematicBackdrop(width: width, height: height)
    }
}

struct CinematicItemSelector<Item: Poster, TopContent: View>: View {

    @Environment(\.frameForParentView)
    private var frameForParentView

    @FocusState
    private var isSectionFocused

    @FocusedValue(\.focusedPoster)
    private var focusedPoster

    @State
    private var selectedPoster: AnyPoster?

    private let action: (Item) -> Void
    private let items: [Item]
    private let topContent: (Item) -> TopContent

    init(
        items: [Item],
        action: @escaping (Item) -> Void,
        @ViewBuilder topContent: @escaping (Item) -> TopContent
    ) {
        self.items = items
        self.action = action
        self.topContent = topContent
    }

    private var parentFrame: CGRect {
        frameForParentView[.scrollView, default: .zero].frame
    }

    private var resolvedSelectedPoster: AnyPoster? {
        selectedPoster ?? items.first.map { AnyPoster($0) }
    }

    private var selectedItem: Item? {
        resolvedSelectedPoster?._poster as? Item
    }

    private func updateSelectedPoster() {
        guard isSectionFocused, let focusedPoster else { return }
        selectedPoster = focusedPoster
    }

    var body: some View {
        // The row's bottom sits `bottomInset` above the viewport's bottom edge, and the
        // next row shows `bottomInset` minus `ContentGroupVStack`'s group spacing of
        // itself. Lowering this drops the row and costs peek one for one; 0 is the floor,
        // where the row reaches the viewport edge and scrolling collapses the tab bar.
        CinematicContentGroupContainer(bottomInset: 100) {
            VStack(alignment: .leading, spacing: 10) {

                if let selectedItem {
                    topContent(selectedItem)
                        .id(selectedItem.hashValue)
                        .transition(.opacity)
                }

                // TODO: fix intrinsic content sizing without frame
                //
                // This is the row's cell height, not padding around it: `rows: 1` divides
                // it straight into the cell, and the artwork fills whatever cell it gets.
                // Track it to `cardWidth / 1.77 + label` — taller crops the frame away,
                // shorter clips the labels. Four columns puts the card at 420pt wide.
                PosterHStack(
                    elements: items,
                    displayType: .landscape,
                    size: .medium
                ) { item, _ in
                    action(item)
                }
                .frame(height: 300)
            }
        }
        .background(alignment: .top) {
            FadeContentTransitionView(
                item: resolvedSelectedPoster,
                debounce: 0.5
            ) { item in
                CinematicBackdropView(
                    item?.landscapeImageSources(
                        environment: CinematicBackdropLayout.environment
                    ) ?? [],
                    targetSize: CinematicBackdropLayout.size
                )
            }
            .overlay {
                Color.black
                    .mask(gradient: .linear) {
                        (location: 0.5, opacity: 0)
                        (location: 0.6, opacity: 0.4)
                        (location: 1, opacity: 1)
                    }
            }
            .frame(height: parentFrame.height)
            .mask(gradient: .linear) {
                (location: 0.82, opacity: 1)
                (location: 0.94, opacity: 0.55)
                (location: 1, opacity: 0)
            }
        }
        .onChange(of: focusedPoster) {
            updateSelectedPoster()
        }
        .onChange(of: isSectionFocused) {
            updateSelectedPoster()
        }
        .focusSection()
        .focused($isSectionFocused)
    }
}

extension CinematicItemSelector where TopContent == EmptyView {

    init(
        items: [Item],
        action: @escaping (Item) -> Void = { _ in }
    ) {
        self.init(
            items: items,
            action: action
        ) { _ in
            EmptyView()
        }
    }
}
