# Native launcher design

The SwiftUI launcher uses a custom branded sidebar on iPad and the system SwiftUI `TabView` on compact screens. Play contains only the game cover and any required game-file setup. Worlds and Servers are deliberately absent from launcher navigation and home shortcuts; players use Minecraft’s own menus after Play. The account sheet opens from a 48-point circular control in the custom page header; signed-in Minecraft names are read-only, while offline names remain editable.

Use semantic UIKit colors and system type so light/dark appearance and Dynamic Type follow the device. Keep Liquid Glass on navigation and controls, using SwiftUI's native glass button styles on iOS 26 and later; older supported systems use bordered buttons and system materials. Content lists retain solid grouped surfaces for legibility. Teal is the primary accent, with orange and indigo reserved for category markers; there is no dominant purple surface or bundled custom font.

Scenery comes from the player's imported title panorama or their world's thumbnail. Neither game assets nor screenshots are bundled with the launcher. Before imports are available, a simple original landscape fallback keeps the layout usable. Avoid restoring the old promotional splash animation, duplicated account panels or device-status chips on Play.

The launcher branch starts from the device-tested build 16 source, before upstream removed the launcher. Native world creation now sends typed JSON through `world-create`, preserving names/seeds with spaces and mapping mode, difficulty, cheats, world type, structures and bonus chest to the existing `WorldOptions`. Hardcore locks Hard difficulty and disables cheats/bonus chest at both UI and engine boundaries. The separate direct-title experiment remains intact. No PR or push is part of this design iteration.

The official `docs/media/brand/mark-dark.svg` is included unchanged as a template image, displayed monochrome. The older world-management views and helper types remain in source for their shared scenery/data helpers, but the launcher exposes no world library, server browser, recent-world carousel or creation entry point. Saved worlds and the game’s own menus are untouched. The launcher no longer fetches those lists at startup. Server descriptions consume legacy Minecraft color/style/RGB codes, with readable accessibility text and semantic reset styling. Unknown section-sign sequences remain literal text.

Compact navigation deliberately uses SwiftUI’s standard `TabView` with only Play, Packs and Settings. The experimental custom capsule, fixed screen-edge offsets, manual scroll-clearance spacer and matched selection animation were removed. The latest SDK supplies native Liquid Glass and system positioning on supported releases, while iOS 18 keeps its normal system tab bar. Other launcher styling and behavior remain unchanged.

This follows Apple’s [Liquid Glass overview](https://developer.apple.com/documentation/technologyoverviews/liquid-glass) and [adoption guidance](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass): prefer standard navigation components, remove custom navigation backgrounds that interfere with the system material, and let system spacing/appearance adapt to the platform and accessibility settings.

The launcher the game presents is `LauncherRoot` (`packaging/ios/Launcher/Root.swift`): Play, Add-ons, Search and
Settings, with the update banner over them. `horizon_launcher_present` builds it and hands `GameLink` the closure
that steps aside on Play. `RealLauncherService` is the app's `LauncherService`: `GameLink` starts and stops the
engine, and `AssetInstaller` puts 26.3's prepared files in place when they are missing (see the packaging README).

The screens this replaced (`HomeView`, `Worlds`, `Servers`, `Packs`, `News`, `Gallery`, the old `Settings` page and
its account views) stay in the tree for one release while the new launcher is tried on a device, so the app keeps a
known-good screen for every path and the in-game Diagnostics and Touch Controls sheets keep the components they
use. Removing them, and the tests that cover them, is the next step once the new launcher has been run on hardware;
the download overlay (`DownloadView.swift`) already drives the asset download rather than the engine's own archive.

The launcher stays on the app's iOS 16 deployment target: the new UI uses `ObservableObject` state and the
`launcherGlass`/`launcherPrimaryButton`/`launcherSecondaryButton` helpers, which take Liquid Glass on iOS 26 and
system materials below it. `ContentUnavailable` stands in for `ContentUnavailableView` (iOS 17), and the tabs are
the system `TabView`, so an iPhone on 16 or 18 sees the same launcher with the material look.
