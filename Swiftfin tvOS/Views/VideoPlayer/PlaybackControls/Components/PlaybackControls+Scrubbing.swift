//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import Foundation
import SwiftUI

extension VideoPlayer.PlaybackControls {

    enum JumpDirection {
        case forward
        case backward
    }

    /// Which press accumulator a jump belongs to. The two run independently so
    /// mixing the axes doesn't reset either session.
    enum JumpAxis {
        /// Left and right, stepping up the ladder.
        case ladder
        /// Up and down, ten minutes at a time.
        case longJump
    }

    // MARK: - Speed boost

    func startSpeedBoost() {
        guard !isSpeedBoosting else { return }

        speedBoostTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [self] _ in
            isSpeedBoosting = true
            containerState.originalPlaybackRate = manager.rate

            let multiplier = Defaults[.VideoPlayer.Gesture.longPressSpeedMultiplier]
            manager.setRate(rate: multiplier.rawValue)

            toaster.present(
                Text(multiplier.displayTitle),
                systemName: "forward.fill"
            )
        }
    }

    func stopSpeedBoost(performJump: Bool = false) {
        speedBoostTimer?.invalidate()
        speedBoostTimer = nil

        if isSpeedBoosting {
            if let originalRate = containerState.originalPlaybackRate {
                manager.setRate(rate: originalRate)

                toaster.present(
                    Text(originalRate, format: .playbackRate),
                    systemName: "forward.fill"
                )
            }

            containerState.originalPlaybackRate = nil
            isSpeedBoosting = false
            return
        }

        if performJump {
            jumpForward()
        }
    }

    // MARK: - Supplement hold

    /// Down seeks on a tap, so the supplement row moves behind a hold. Mirrors
    /// the speed boost: whatever the hold does suppresses the release's jump.
    func startSupplementHold() {
        guard supplementHoldTimer == nil else { return }

        supplementHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [self] _ in
            supplementHoldTimer = nil

            // Nothing to open, so let the release jump after all
            guard manager.supplements.isNotEmpty else { return }

            // The viewer changed their mind about the jump they'd queued
            cancelPendingJump(axis: .longJump)

            didOpenSupplementOnHold = true
            containerState.isSupplementRowFocusRequested = true
        }
    }

    func stopSupplementHold(performJump: Bool = false) {
        supplementHoldTimer?.invalidate()
        supplementHoldTimer = nil

        if didOpenSupplementOnHold {
            didOpenSupplementOnHold = false
            return
        }

        if performJump {
            longJumpBackward()
        }
    }

    // MARK: - Jumps

    func jumpForward() {
        jump(axis: .ladder, direction: .forward)
    }

    func jumpBackward() {
        jump(axis: .ladder, direction: .backward)
    }

    func longJumpForward() {
        jump(axis: .longJump, direction: .forward)
    }

    func longJumpBackward() {
        jump(axis: .longJump, direction: .backward)
    }

    /// Counts the press, then asks for the session's running total.
    ///
    /// The total is what a session of this many presses is worth end to end,
    /// not what this press adds — `scheduleJump` seeks only the part that
    /// hasn't gone in yet. That's what lets the ladder escalate at a natural
    /// press cadence instead of only inside one debounce window.
    private func jump(axis: JumpAxis, direction: JumpDirection) {
        let observer = observer(for: axis)

        switch direction {
        case .forward:
            observer.jumpForward()
        case .backward:
            observer.jumpBackward()
        }

        // A fresh session, or a direction change that restarted one
        if observer.jumps == 1 {
            setApplied(.zero, for: axis)
        }

        let total = sessionTotal(for: axis, pressCount: observer.jumps)

        toaster.present(
            Text(total, format: .minuteSecondsAbbreviated),
            systemName: direction == .forward ? "goforward" : "gobackward"
        )

        containerState.timer.poke()
        scheduleJump(axis: axis, direction: direction, total: total)
    }

    private func scheduleJump(axis: JumpAxis, direction: JumpDirection, total: Duration) {
        cancelPendingWork(for: axis)

        let remaining = total - applied(for: axis)

        // Already at the top of the ladder
        guard remaining > .zero else {
            setApplied(total, for: axis)
            return
        }

        // Captured because a work item outlives the item it was scheduled
        // against. Now that a jump can itself advance the queue, the other
        // axis's pending work can come due pointing at an episode already gone.
        let scheduledItemID = manager.item.id

        let work = DispatchWorkItem { [weak manager, weak containerState] in
            guard let manager, let containerState else { return }
            guard manager.item.id == scheduledItemID else { return }

            let signed = direction == .forward ? remaining : .zero - remaining

            switch VideoPlayerJumpDistance.resolve(
                offset: signed,
                from: manager.seconds,
                runtime: manager.item.runtime
            ) {
            case let .seek(offset):
                applyJump(offset, on: manager)

            case let .reachesEnd(clamped):
                // The session is over and the item is gone, so nothing below
                // applies — and writing the applied total would put it against
                // a session that has just been reset.
                if advancePastEnd(manager: manager, containerState: containerState) {
                    return
                }

                // Nothing to advance to, or the viewer already said this should
                // be the last one: land short of the end and play it out, which
                // is what this jump has always done.
                applyJump(clamped, on: manager)
            }

            // Recorded even when the clamp swallowed the seek, so a further
            // press in the same session doesn't retry the same dead ground
            switch axis {
            case .ladder:
                containerState.appliedLadderJump = total
            case .longJump:
                containerState.appliedLongJump = total
            }
        }

        setPendingWork(work, for: axis)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // MARK: - Cancellation

    func cancelPendingWork(for axis: JumpAxis) {
        switch axis {
        case .ladder:
            pendingLadderJumpWork?.cancel()
            pendingLadderJumpWork = nil
        case .longJump:
            pendingLongJumpWork?.cancel()
            pendingLongJumpWork = nil
        }
    }

    /// Drops a queued jump and ends its session.
    func cancelPendingJump(axis: JumpAxis) {
        cancelPendingWork(for: axis)
        observer(for: axis).reset()
        setApplied(.zero, for: axis)
    }

    /// Ends both sessions. Used when the item changes under a queued jump —
    /// the work item outlives the item it was scheduled against — and on
    /// teardown.
    func cancelPendingJumps() {
        cancelPendingWork(for: .ladder)
        cancelPendingWork(for: .longJump)
        containerState.endJumpSessions()
    }

    // MARK: - Per-axis accessors

    private func observer(for axis: JumpAxis) -> JumpProgressObserver {
        switch axis {
        case .ladder:
            containerState.jumpProgressObserver
        case .longJump:
            containerState.longJumpProgressObserver
        }
    }

    private func sessionTotal(for axis: JumpAxis, pressCount: Int) -> Duration {
        switch axis {
        case .ladder:
            VideoPlayerJumpDistance.ladderTotal(pressCount: pressCount)
        case .longJump:
            VideoPlayerJumpDistance.longJumpTotal(
                pressCount: pressCount,
                runtime: manager.item.runtime
            )
        }
    }

    private func applied(for axis: JumpAxis) -> Duration {
        switch axis {
        case .ladder:
            containerState.appliedLadderJump
        case .longJump:
            containerState.appliedLongJump
        }
    }

    private func setApplied(_ value: Duration, for axis: JumpAxis) {
        switch axis {
        case .ladder:
            containerState.appliedLadderJump = value
        case .longJump:
            containerState.appliedLongJump = value
        }
    }

    private func setPendingWork(_ work: DispatchWorkItem?, for axis: JumpAxis) {
        switch axis {
        case .ladder:
            pendingLadderJumpWork = work
        case .longJump:
            pendingLongJumpWork = work
        }
    }
}

// MARK: - Jump execution

// Free functions rather than methods: the jump work item weakly captures the
// manager and container state and never captures the view, and that has to stay
// true or a queued jump keeps a dead view alive.

@MainActor
private func applyJump(_ offset: Duration, on manager: MediaPlayerManager) {
    if offset > .zero {
        manager.proxy?.jumpForward(offset)
    } else if offset < .zero {
        manager.proxy?.jumpBackward(.zero - offset)
    }
}

/// Advances the queue in place of a jump that ran off the end, reporting the
/// outgoing item as finished. Returns whether it could.
///
/// `enableNextEpisodeAutoPlay` is deliberately not consulted: that setting
/// governs advancing on its own at the end of an item, and a press is not that.
/// Gating on it would leave a viewer who turned it off unable to ever seek past
/// the end, which is the complaint this exists to fix.
///
/// `isAutoPlayCancelled` is honoured, because dismissing the up next card is a
/// statement about this item rather than a standing preference — and falling
/// back to playing the tail out still takes them to the end, then exits.
@MainActor
private func advancePastEnd(
    manager: MediaPlayerManager,
    containerState: VideoPlayerContainerState
) -> Bool {
    guard !manager.isStopping,
          !manager.isAutoPlayCancelled,
          manager.item.isLiveStream != true,
          let runtime = manager.item.runtime,
          let nextItem = manager.queue?.nextItem
    else { return false }

    // The tail was skipped on purpose, so the server has to hear what it would
    // have heard had it played out. Without this the stop report carries the
    // position the press came from and the item keeps a resume point.
    manager.finishCurrentItem(at: runtime)

    // Before the advance: the press accumulator would otherwise carry into the
    // next item and start its ladder mid-climb.
    containerState.endJumpSessions()
    containerState.isPresentingUpNext = false

    manager.playNewItem(provider: nextItem)

    return true
}
