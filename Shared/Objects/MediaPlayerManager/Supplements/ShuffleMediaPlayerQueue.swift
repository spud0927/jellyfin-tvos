//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import CollectionHStack
import Combine
import Defaults
import Foundation
import JellyfinAPI
import SwiftUI

/// A fixed running order drawn once and played through.
///
/// Unlike `EpisodeMediaPlayerQueue`, which asks the server what comes next as it
/// goes, the whole order is decided up front - there is no "next" to ask for when
/// the ordering is random, and asking twice would give two different answers.
/// The list arrives already shuffled by the server; nothing is reordered here.
@MainActor
class ShuffleMediaPlayerQueue: ViewModel, MediaPlayerQueue {

    weak var manager: MediaPlayerManager? {
        didSet {
            cancellables = []
            guard let manager else { return }
            manager.$playbackItem
                .sink { [weak self] newItem in
                    self?.didReceive(newItem: newItem)
                }
                .store(in: &cancellables)
        }
    }

    let displayTitle: String
    let id: String = "ShuffleMediaPlayerQueue"

    @Published
    var nextItem: MediaPlayerItemProvider? = nil
    @Published
    var previousItem: MediaPlayerItemProvider? = nil

    @Published
    var hasNextItem: Bool = false
    @Published
    var hasPreviousItem: Bool = false

    lazy var hasNextItemPublisher: Published<Bool>.Publisher = $hasNextItem
    lazy var hasPreviousItemPublisher: Published<Bool>.Publisher = $hasPreviousItem
    lazy var nextItemPublisher: Published<MediaPlayerItemProvider?>.Publisher = $nextItem
    lazy var previousItemPublisher: Published<MediaPlayerItemProvider?>.Publisher = $previousItem

    /// The running order, as the server drew it.
    let items: [BaseItemDto]

    init(items: [BaseItemDto], displayTitle: String) {
        self.items = items
        self.displayTitle = displayTitle
        super.init()
    }

    var videoPlayerBody: some PlatformView {
        ShuffleOverlay(queue: self)
    }

    /// Position is found by id rather than tracked with a counter: the player can
    /// be sent to any entry from the queue overlay, so an incrementing index would
    /// drift the moment someone skipped ahead.
    private func didReceive(newItem: MediaPlayerItem?) {
        guard let itemID = newItem?.baseItem.id,
              let index = items.firstIndex(where: { $0.id == itemID })
        else {
            nextItem = nil
            previousItem = nil
            hasNextItem = false
            hasPreviousItem = false
            return
        }

        let next = items[safe: index + 1].map(provider(for:))
        let previous = items[safe: index - 1].map(provider(for:))

        nextItem = next
        previousItem = previous
        hasNextItem = next != nil
        hasPreviousItem = previous != nil
    }

    /// Every entry starts from the beginning. A shuffle is not a continuation, and
    /// dropping into the middle of something because it was half-watched months ago
    /// is not what was asked for.
    fileprivate func provider(for item: BaseItemDto) -> MediaPlayerItemProvider {
        MediaPlayerItemProvider(item: item) { [weak self] item in
            let bitrate = await self?.manager?.playbackBitrate ?? Defaults[.VideoPlayer.Playback.appMaximumBitrate]

            return try await MediaPlayerItem.build(for: item, requestedBitrate: bitrate) {
                $0.userData?.playbackPositionTicks = .zero
            }
        }
    }
}

extension ShuffleMediaPlayerQueue {

    private struct ShuffleOverlay: PlatformView {

        @EnvironmentObject
        private var manager: MediaPlayerManager

        @ObservedObject
        var queue: ShuffleMediaPlayerQueue

        private func select(item: BaseItemDto) {
            manager.playNewItem(provider: queue.provider(for: item))
        }

        @ViewBuilder
        private var contentView: some View {
            #if os(tvOS)
            CollectionHStack(
                uniqueElements: queue.items,
                id: \.id,
                layout: .grid(columns: 5, rows: 1, columnTrailingInset: 0)
            ) { item in
                QueueButton(item: item) {
                    select(item: item)
                }
            }
            .ignoresSafeArea(.container, edges: .horizontal)
            .focusSection()
            #else
            CollectionHStack(
                uniqueElements: queue.items,
                id: \.id,
                layout: .minimumWidth(columnWidth: 170, rows: 1)
            ) { item in
                QueueButton(item: item) {
                    select(item: item)
                }
            }
            .clipsToBounds(false)
            .insets(horizontal: EdgeInsets.edgePadding)
            .itemSpacing(EdgeInsets.edgePadding / 2)
            .scrollBehavior(.continuousLeadingEdge)
            #endif
        }

        var iOSView: some View {
            contentView
        }

        var tvOSView: some View {
            contentView
        }
    }

    private struct QueueButton: View {

        @EnvironmentObject
        private var manager: MediaPlayerManager

        let item: BaseItemDto
        let action: () -> Void

        var body: some View {
            PosterButton(
                item: item,
                displayType: .landscape
            ) { _ in
                action()
            }
            .isSelected(manager.item.id == item.id)
        }
    }
}
