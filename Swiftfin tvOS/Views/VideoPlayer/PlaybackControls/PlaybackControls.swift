//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

extension VideoPlayer {

    struct PlaybackControls: View {

        @EnvironmentObject
        var containerState: VideoPlayerContainerState
        @EnvironmentObject
        var manager: MediaPlayerManager

        @Toaster
        var toaster: ToastProxy

        @FocusState
        private var isPlaybackProgressFocused: Bool

        @State
        var speedBoostTimer: Timer?
        @State
        var isSpeedBoosting: Bool = false
        @State
        var supplementHoldTimer: Timer?
        @State
        var didOpenSupplementOnHold: Bool = false
        @State
        var pendingLadderJumpWork: DispatchWorkItem?
        @State
        var pendingLongJumpWork: DispatchWorkItem?

        var body: some View {
            VStack(spacing: 30) {

                // Not gated on the overlay: these have to appear while the
                // controls are hidden, which is the normal playback state
                UpNextCard()

                SkipPill()

                // No toolbar: up is a jump now, and nothing else reaches a row
                // above the transport bar

                PlaybackProgress()
                    .focused($isPlaybackProgressFocused)
                    .fixedSize(horizontal: false, vertical: true)
                    .isVisible(
                        (containerState.isPresentingOverlay || containerState.isScrubbing) &&
                            !containerState.isPresentingSupplement
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .edgePadding(.horizontal)
            .animation(.easeInOut(duration: 0.25), value: containerState.isPresentingSupplement)
            .animation(.easeInOut(duration: 0.25), value: containerState.isPresentingOverlay)
            .animation(.linear(duration: 0.1), value: containerState.isScrubbing)
            .alert(L10n.closePlayer, isPresented: $containerState.isPresentingCloseConfirmation) {
                Button(L10n.cancel, role: .cancel) {}

                Button(L10n.ok, role: .destructive) {
                    manager.stop()
                }
            } message: {
                Text(L10n.closePlayerWarning)
            }
            .onFirstAppear {
                containerState.isPresentingOverlay = true
                isPlaybackProgressFocused = true
            }
            .onChange(of: containerState.isPresentingOverlay) { _, _ in
                isPlaybackProgressFocused = true
            }
            .onChange(of: manager.playbackRequestStatus) { _, newValue in
                if newValue == .paused, !containerState.isPresentingOverlay {
                    containerState.isPresentingOverlay = true
                }
            }
            .onChange(of: manager.state) { _, newValue in
                // The slider is disabled while the item loads, so it can't
                // accept focus and the request `onFirstAppear` makes is dropped.
                // Nothing asked again once it could land, which left the
                // transport bar unfocused for the whole first item.
                guard newValue == .playback,
                      containerState.isPresentingOverlay,
                      !containerState.isPresentingSupplement
                else { return }

                containerState.isProgressBarFocused = true
                isPlaybackProgressFocused = true
            }
            .onReceive(containerState.containerView?.onPressEvent ?? .init()) { press in
                handlePressEvent(press)
            }
            .onChange(of: containerState.isProgressBarFocused) { _, newValue in
                if !newValue {
                    containerState.cancelScrub()

                    if isSpeedBoosting {
                        stopSpeedBoost()
                    }

                    // A hold that opened the row caused this unfocus, and its
                    // release still has to find the latch set. Any other way of
                    // losing focus mid-hold has to drop the timer, or it fires
                    // later and yanks focus into the row out of nowhere.
                    if supplementHoldTimer != nil, !didOpenSupplementOnHold {
                        stopSupplementHold()
                    }
                }
            }
            .onChange(of: manager.item.id) { _, _ in
                // A queued jump outlives the item it was scheduled against
                cancelPendingJumps()
            }
            .onDisappear {
                cancelPendingJumps()

                speedBoostTimer?.invalidate()
                speedBoostTimer = nil
                supplementHoldTimer?.invalidate()
                supplementHoldTimer = nil
                didOpenSupplementOnHold = false
            }
        }
    }
}
