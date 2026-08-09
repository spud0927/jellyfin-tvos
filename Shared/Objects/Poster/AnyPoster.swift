//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import SwiftUI

/// Build a concrete poster's `Environment` from the type-erased one.
///
/// `AnyPoster` can't know the underlying poster's `Environment` type, so start from its
/// default value and carry over the options it understands. An erased environment that
/// was left at `.default` therefore resolves to the concrete default, unchanged.
private func anyPosterEnvironment<E: WithDefaultValue>(
    from environment: AnyPoster.Environment
) -> E {
    var resolved = E.default

    guard var options = resolved as? WithImageSourceOptions else { return resolved }

    options.maxWidth = environment.maxWidth
    options.maxHeight = environment.maxHeight
    options.quality = environment.quality

    if var fillPreference = options as? WithImageFillPreference {
        fillPreference.fill = environment.fill
        resolved = fillPreference as! E
    } else {
        resolved = options as! E
    }

    return resolved
}

private func anyPosterPortraitImageSources(
    for poster: some Poster,
    environment: AnyPoster.Environment
) -> [ImageSource] {
    poster.portraitImageSources(environment: anyPosterEnvironment(from: environment))
}

private func anyPosterLandscapeImageSources(
    for poster: some Poster,
    environment: AnyPoster.Environment
) -> [ImageSource] {
    poster.landscapeImageSources(environment: anyPosterEnvironment(from: environment))
}

private func anyPosterSquareImageSources(
    for poster: some Poster,
    environment: AnyPoster.Environment
) -> [ImageSource] {
    poster.squareImageSources(environment: anyPosterEnvironment(from: environment))
}

private func anyPosterImageSources(
    for poster: some Poster,
    displayType: PosterDisplayType,
    size: PosterDisplayType.Size
) -> [ImageSource] {
    poster.imageSources(for: displayType, size: size)
}

struct AnyPoster: Poster {

    struct ID: Hashable {
        let posterType: ObjectIdentifier
        let value: AnyHashable
    }

    struct Environment: WithDefaultValue, WithImageFillPreference, WithImageSourceOptions {

        var maxWidth: CGFloat?
        var maxHeight: CGFloat?
        var quality: Int?
        var fill: Bool = false

        static var `default`: Self {
            .init()
        }

        /// Environment for a full-bleed backdrop that is cropped by the server to exactly
        /// `width` x `height`, so every item fills the frame identically no matter how its
        /// source artwork was cropped or what resolution it was stored at.
        static func cinematicBackdrop(
            width: CGFloat,
            height: CGFloat,
            quality: Int = 90
        ) -> Self {
            .init(
                maxWidth: width,
                maxHeight: height,
                quality: quality,
                fill: true
            )
        }
    }

    let _poster: any Poster

    private let _id: ID
    private let _withLandscapeImages: ((Environment) -> [ImageSource])?

    init<P: Poster>(
        _ poster: P,
        _withLandscapeImages: ((Environment) -> [ImageSource])? = nil
    ) {
        self._poster = poster
        self._id = ID(
            posterType: ObjectIdentifier(P.self),
            value: AnyHashable(poster.id)
        )
        self._withLandscapeImages = _withLandscapeImages
    }

    var preferredPosterDisplayType: PosterDisplayType {
        _poster.preferredPosterDisplayType
    }

    var displayTitle: String {
        _poster.displayTitle
    }

    var subtitle: String? {
        _poster.subtitle
    }

    var systemImage: String {
        _poster.systemImage
    }

    var id: ID {
        _id
    }

    var posterLabel: some View {
        _poster.posterLabel
            .eraseToAnyView()
    }

    var posterContextMenu: some View {
        _poster.posterContextMenu
            .eraseToAnyView()
    }

    func posterOverlay(for displayType: PosterDisplayType) -> some View {
        _poster.posterOverlay(for: displayType)
            .eraseToAnyView()
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    func portraitImageSources(
        environment: Environment
    ) -> [ImageSource] {
        anyPosterPortraitImageSources(for: _poster, environment: environment)
    }

    func landscapeImageSources(
        environment: Environment
    ) -> [ImageSource] {
        if let _withLandscapeImages {
            _withLandscapeImages(environment)
        } else {
            anyPosterLandscapeImageSources(for: _poster, environment: environment)
        }
    }

    func squareImageSources(
        environment: Environment
    ) -> [ImageSource] {
        anyPosterSquareImageSources(for: _poster, environment: environment)
    }

    func imageSources(
        for displayType: PosterDisplayType,
        size: PosterDisplayType.Size,
        environment: Environment
    ) -> [ImageSource] {
        if displayType == .landscape, let _withLandscapeImages {
            _withLandscapeImages(
                imageSourceEnvironment(
                    for: displayType,
                    size: size,
                    environment: environment
                )
            )
        } else {
            anyPosterImageSources(
                for: _poster,
                displayType: displayType,
                size: size
            )
        }
    }

    private func imageSourceEnvironment(
        for displayType: PosterDisplayType,
        size: PosterDisplayType.Size,
        environment: Environment
    ) -> Environment {
        var environment = environment
        environment.maxWidth = size.width(for: displayType)
        environment.quality = size.quality

        return environment
    }

    func transform(image: Image, displayType: PosterDisplayType) -> some View {
        _poster.transform(image: image, displayType: displayType)
            .eraseToAnyView()
    }

    static func == (lhs: AnyPoster, rhs: AnyPoster) -> Bool {
        lhs.id == rhs.id
    }
}
