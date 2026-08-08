//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation

/// How far a directional press seeks in the tvOS player.
///
/// Kept free of view state so the ladder, the short item ratio, and the
/// clamping can be tested directly.
enum VideoPlayerJumpDistance {

    // MARK: - Ladder

    /// What a session of one, two, three ... left or right presses asks for
    /// in total. Fixed rather than a configured interval multiplied by the
    /// press count: multiplying a small interval made a long jump take an
    /// unreasonable number of presses.
    static let ladder: [Duration] = [
        .seconds(30),
        .seconds(60),
        .seconds(120),
        .seconds(180),
        .seconds(300),
    ]

    /// The total distance `pressCount` presses ask for, counting the first
    /// press as one. Presses past the end of the ladder stay on the last
    /// step, so leaning on the button settles at five minutes.
    static func ladderTotal(pressCount: Int) -> Duration {
        guard pressCount > 0, let last = ladder.last else { return .zero }
        guard pressCount < ladder.count else { return last }

        return ladder[pressCount - 1]
    }

    // MARK: - Long jump

    /// What one up or down press asks for on a full length item.
    static let longJump: Duration = .minutes(10)

    /// Below this runtime a long jump is scaled to the item instead, so a
    /// twenty minute episode isn't crossed in two presses.
    static let shortItemRuntime: Duration = .minutes(30)

    /// The distance one up or down press asks for: a third of anything
    /// shorter than `shortItemRuntime`, which meets `longJump` exactly at the
    /// cutoff. An unknown runtime is treated as full length.
    static func longJumpDistance(runtime: Duration?) -> Duration {
        guard let runtime, runtime > .zero, runtime < shortItemRuntime else {
            return longJump
        }

        return runtime / 3
    }

    /// The total distance `pressCount` long jumps ask for.
    static func longJumpTotal(pressCount: Int, runtime: Duration?) -> Duration {
        longJumpDistance(runtime: runtime) * max(1, pressCount)
    }

    // MARK: - Clamping

    /// How far short of the end a forward jump stops, so a jump can't trip
    /// end of file and advance the queue when the viewer only meant to skip
    /// ahead. The up next card and skip pill own that window.
    static let endGuard: Duration = .seconds(5)

    /// Trims a signed offset so a jump can't land before the start or run off
    /// the end, returning the offset to actually apply. `.zero` means there is
    /// nowhere left to go.
    ///
    /// An unknown runtime only clamps the low end.
    static func clamped(
        offset: Duration,
        from position: Duration,
        runtime: Duration?
    ) -> Duration {
        var target = max(.zero, position + offset)

        if let runtime, runtime > .zero {
            // Don't drag the viewer backwards for already being inside the guard
            target = min(target, max(position, runtime - endGuard))
        }

        return target - position
    }
}
