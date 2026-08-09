//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

/// A full-bleed backdrop that adapts to the artwork it is given.
///
/// Filling the frame assumes artwork that is both landscape and roughly as large as the
/// frame. Libraries hold plenty that is neither: portrait frame grabs, and stills stored
/// far below screen resolution. Filling with those scales them several times over, which
/// reads as a broken zoom or as mush, and no request parameter can fix it because the
/// detail was never there.
///
/// Such artwork is instead drawn whole and no larger than `maximumUpscale`, over a
/// blurred copy of itself that covers the rest of the frame.
struct CinematicBackdropView: View {

    /// Artwork at least this wide relative to its height is eligible to fill. Sits well
    /// below 16:10 so landscape art is never letterboxed, and well above 3:4 so portrait
    /// art never fills.
    private static let minimumFillAspectRatio: CGFloat = 1.3

    /// How far artwork may be enlarged before it stops being drawn full-bleed. Past this
    /// the upscaling is obvious enough that a smaller, sharper image reads better.
    private static let maximumUpscale: CGFloat = 2

    private let sources: [ImageSource]
    private let targetSize: CGSize

    init(_ sources: [ImageSource], targetSize: CGSize) {
        self.sources = sources
        self.targetSize = targetSize
    }

    var body: some View {
        ImageView(sources)
            .image { uiImage in
                let size = uiImage.size

                if Self.shouldFill(imageSize: size, targetSize: targetSize) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ConstrainedBackdrop(
                        uiImage: uiImage,
                        maximumSize: CGSize(
                            width: size.width * Self.maximumUpscale,
                            height: size.height * Self.maximumUpscale
                        )
                    )
                }
            }
            .failure {
                EmptyView()
            }
    }

    /// Artwork fills only when it is landscape and close enough to the frame's size that
    /// covering it does not visibly enlarge it.
    private static func shouldFill(imageSize: CGSize, targetSize: CGSize) -> Bool {
        guard imageSize.width > 0, imageSize.height > 0 else { return false }
        guard imageSize.width / imageSize.height >= minimumFillAspectRatio else { return false }

        let scaleToFill = max(
            targetSize.width / imageSize.width,
            targetSize.height / imageSize.height
        )

        return scaleToFill <= maximumUpscale
    }
}

private struct ConstrainedBackdrop: View {

    let uiImage: UIImage
    let maximumSize: CGSize

    var body: some View {
        ZStack {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .blur(radius: 60, opaque: true)
                .overlay {
                    Color.black
                        .opacity(0.4)
                }

            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(
                    maxWidth: maximumSize.width,
                    maxHeight: maximumSize.height
                )
        }
    }
}
