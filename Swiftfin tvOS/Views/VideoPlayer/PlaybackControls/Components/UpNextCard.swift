//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import JellyfinAPI
import SwiftUI

extension VideoPlayer.PlaybackControls {

    /// Shown near the end of an episode, counting down into the next one.
    ///
    /// Holds no focusable views on purpose. While the overlay is hidden the
    /// container swallows presses to reveal it, so select/play/menu for this
    /// card are handled there against `containerState.isPresentingUpNext`.
    struct UpNextCard: View {

        /// How long before the end of the episode the card appears.
        static let leadTime: Duration = .seconds(30)

        /// The poster is sized explicitly in both dimensions on purpose.
        /// `posterStyle` uses a `.fill` content mode, so pinning width alone
        /// leaves the height following whatever the parent proposes — and the
        /// overlay stack is `maxHeight: .infinity`, so the poster grew to fill
        /// the screen and took the card with it.
        private static let posterWidth: CGFloat = 200
        private static let posterHeight: CGFloat = posterWidth / 1.77

        @Default(.accentColor)
        private var accentColor

        @EnvironmentObject
        private var containerState: VideoPlayerContainerState
        @EnvironmentObject
        private var manager: MediaPlayerManager

        @State
        private var hasTriggeredNext = false
        @State
        private var remainingSeconds: Int?

        private var nextEpisode: BaseItemDto? {
            manager.queue?.nextItem?.item
        }

        private var isAutoPlayEnabled: Bool {
            manager.userSession?.user.data.configuration?.enableNextEpisodeAutoPlay == true
        }

        // `evaluate` runs on every seconds tick, and `@Published` fires whether
        // or not the value changed. An unguarded write here republishes
        // `containerState` several times a second, re-rendering everything that
        // holds it - including an open Menu, which visibly flickers.
        private func show(remaining: Int) {
            if remainingSeconds != remaining {
                remainingSeconds = remaining
            }

            if !containerState.isPresentingUpNext {
                containerState.isPresentingUpNext = true
            }
        }

        private func hide() {
            if remainingSeconds != nil {
                remainingSeconds = nil
            }

            if containerState.isPresentingUpNext {
                containerState.isPresentingUpNext = false
            }
        }

        private func evaluate(seconds: Duration) {
            guard !manager.isAutoPlayCancelled,
                  !manager.isStopping,
                  isAutoPlayEnabled,
                  let nextItem = manager.queue?.nextItem,
                  manager.item.isLiveStream != true,
                  let runtime = manager.item.runtime
            else {
                hide()
                return
            }

            let remaining = runtime - seconds

            guard remaining <= Self.leadTime else {
                hide()
                return
            }

            // Drive the advance from here rather than waiting on the player's
            // own ended event, which VLC can send early or not at all.
            guard remaining > .zero else {
                guard !hasTriggeredNext else { return }

                hasTriggeredNext = true
                hide()
                manager.playNewItem(provider: nextItem)
                return
            }

            show(remaining: max(1, Int(remaining.seconds.rounded())))
        }

        /// The affordance the Next Episode pill used to be, now sitting with the
        /// artwork and title it was missing.
        ///
        /// Not a `Button` — the card holds no focusable views, so this only
        /// advertises what select and play already do through the container.
        @ViewBuilder
        private var actionHint: some View {
            HStack(spacing: 8) {
                Image(systemName: "forward.end.fill")
                    .foregroundStyle(accentColor)

                Text(L10n.play)
                    .fontWeight(.semibold)
            }
            .font(.caption)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(.white.opacity(0.15), lineWidth: 1)
            )
        }

        @ViewBuilder
        private func card(for episode: BaseItemDto, remaining: Int) -> some View {
            HStack(alignment: .center, spacing: 24) {
                ImageView(episode.imageSource(.primary, environment: ImageSourceOptions(maxWidth: 400)))
                    .failure {
                        SystemImageContentView(systemName: episode.systemImage)
                    }
                    .posterStyle(.landscape, contentMode: .fit)
                    .frame(width: Self.posterWidth, height: Self.posterHeight)
                    .posterShadow()

                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.nextUp)
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .foregroundStyle(accentColor)

                    // The text column is only about 420pt wide once the poster
                    // and padding are taken out, so `title3` on one line fit
                    // barely a couple of words of a real episode title. Two
                    // lines with a floor to shrink into covers long ones without
                    // making short ones timid.
                    Text(episode.displayTitle)
                        .font(.headline)
                        .fontWeight(.semibold)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let seasonEpisodeLabel = episode.seasonEpisodeLabel {
                        Text(seasonEpisodeLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Text(L10n.upNextPlayingIn(remaining))
                        .font(.caption)
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)

                    actionHint
                        .padding(.top, 10)
                }

                Spacer(minLength: 0)
            }
            .padding(28)
            .frame(width: 700, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }

        var body: some View {
            // Collapses to nothing when hidden so the transport controls
            // below keep their layout
            Group {
                if let remainingSeconds, let nextEpisode {
                    card(for: nextEpisode, remaining: remainingSeconds)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            // Take the ideal height and no more. A flexible child that grows
            // into the overlay stack's slack also squeezes its siblings, which
            // is what left the skip pill with no room to render.
            .fixedSize(horizontal: false, vertical: true)
            .animation(.easeInOut(duration: 0.3), value: remainingSeconds == nil)
            .onReceive(manager.secondsBox.$value) { evaluate(seconds: $0) }
            .onReceive(manager.$playbackItem) { _ in
                hasTriggeredNext = false
                hide()
            }
            .onDisappear(perform: hide)
        }
    }
}
