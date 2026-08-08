//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

extension VideoPlayer.PlaybackControls {

    func handlePressEvent(_ press: VideoPlayer.UIVideoPlayerContainerViewController.PressEvent) {

        if !containerState.isPresentingOverlay {
            containerState.isPresentingOverlay = true
            press.resolve(.handled)
            return
        }

        switch press.type {
        case .leftArrow:
            handleLeftArrow(press)
        case .rightArrow:
            handleRightArrow(press)
        case .upArrow:
            handleUpArrow(press)
        case .downArrow:
            handleDownArrow(press)
        default:
            containerState.timer.poke()
            press.resolve(.fallback)
        }
    }

    /// Jumps belong to the transport bar, which is anywhere a supplement isn't:
    /// focusing a supplement tab presents it, so a presented supplement is the
    /// same statement as "focus is down there". Leaving it is the one case that
    /// has to fall through, and the focus boundary handles that.
    ///
    /// Deliberately *not* gated on `isProgressBarFocused`. The slider is
    /// disabled while the item loads, so it can't accept focus at playback
    /// start and the request `onFirstAppear` makes is dropped — which left the
    /// first presses doing nothing, or falling into the supplement row.
    private var canJump: Bool {
        !containerState.isPresentingSupplement
    }

    /// A live stream has no runtime to jump within, so up and down keep moving
    /// focus there and the supplement row stays a tap away.
    private var canLongJump: Bool {
        canJump && !manager.item.isLiveStream
    }

    /// Focus may still be on the backstop when the first press lands, so pull
    /// it onto the slider as the jump goes in. Idempotent, and only ever called
    /// once a jump has cleared `canJump` — asserting it while a supplement is
    /// presented would dismiss the supplement.
    private func claimProgressBarFocus() {
        guard !containerState.isProgressBarFocused else { return }

        containerState.isProgressBarFocused = true
    }

    private func handleLeftArrow(
        _ press: VideoPlayer.UIVideoPlayerContainerViewController.PressEvent
    ) {
        guard canJump else {
            press.resolve(.fallback)
            return
        }

        claimProgressBarFocus()

        switch press.phase {
        case .began:
            press.resolve(.handled)

        case .ended, .cancelled:
            jumpBackward()
            press.resolve(.handled)

        default:
            press.resolve(.fallback)
        }
    }

    private func handleRightArrow(
        _ press: VideoPlayer.UIVideoPlayerContainerViewController.PressEvent
    ) {
        guard canJump else {
            press.resolve(.fallback)
            return
        }

        claimProgressBarFocus()

        switch press.phase {
        case .began:
            startSpeedBoost()
            press.resolve(.handled)

        case .ended, .cancelled:
            stopSpeedBoost(performJump: true)
            press.resolve(.handled)

        default:
            press.resolve(.fallback)
        }
    }

    private func handleUpArrow(
        _ press: VideoPlayer.UIVideoPlayerContainerViewController.PressEvent
    ) {
        guard canLongJump else {
            press.resolve(.fallback)
            return
        }

        claimProgressBarFocus()

        // Nothing sits above the transport bar any more, so swallowing the
        // press is all it takes to keep focus on the slider
        switch press.phase {
        case .began:
            press.resolve(.handled)

        case .ended, .cancelled:
            longJumpForward()
            press.resolve(.handled)

        default:
            press.resolve(.fallback)
        }
    }

    private func handleDownArrow(
        _ press: VideoPlayer.UIVideoPlayerContainerViewController.PressEvent
    ) {
        // A hold that opened the supplement row already presented a supplement,
        // so `canLongJump` is false by the time the release arrives. It has to
        // be swallowed here — left to fall through it would reach the focus
        // engine and push focus on down out of the tab row.
        if didOpenSupplementOnHold {
            if press.phase != .began {
                stopSupplementHold()
            }

            press.resolve(.handled)
            return
        }

        guard canLongJump else {
            press.resolve(.fallback)
            return
        }

        claimProgressBarFocus()

        switch press.phase {
        case .began:
            startSupplementHold()
            press.resolve(.handled)

        case .ended, .cancelled:
            stopSupplementHold(performJump: true)
            press.resolve(.handled)

        default:
            press.resolve(.fallback)
        }
    }
}
