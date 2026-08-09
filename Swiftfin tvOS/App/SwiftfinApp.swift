//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

@main
struct SwiftfinApp: App {

    init() {
        Self.configure()

        UINavigationBar.appearance().titleTextAttributes = [.foregroundColor: UIColor.label]

        // the cinematic backdrop runs under the tab bar, so let it show through rather
        // than sit behind an opaque strip
        let transparentTabBar = UITabBarAppearance()
        transparentTabBar.configureWithTransparentBackground()

        UITabBar.appearance().standardAppearance = transparentTabBar
        UITabBar.appearance().scrollEdgeAppearance = transparentTabBar
    }

    var body: some Scene {
        WindowGroup {
            OverlayToastView {
                WithUserAuthentication {
                    RootView()
                }
            }
        }
    }
}
