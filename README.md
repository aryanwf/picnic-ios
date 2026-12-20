# Picnic (iOS)

A native SwiftUI remake of [picnic.photos](https://picnic.photos): swipe to sort your photo library and free up space. Everything stays on device. There are no ads, no swipe caps and no tracking.

- iOS 17+, SwiftUI, SwiftData, PhotoKit. No third-party dependencies.
- The Xcode project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`. The `.xcodeproj` is not checked in.

## Build

```sh
brew install xcodegen
xcodegen
open Picnic.xcodeproj
```

CI (`.github/workflows/build.yml`) builds an unsigned `Picnic.ipa` on every push to `main` and publishes it to the rolling [`latest`](../../releases/tag/latest) release, together with a `version.json` manifest. The marketing version comes from `VERSION`. The build number is the CI run number.

## Layout

```
Picnic/
  App/            entry point, AppState, root view, tab shell
  DesignSystem/   "Midnight Picnic" tokens, fonts, components, motion, haptics
  Core/
    Photos/       PhotoLibraryService (PhotoKit), DeckSource, YearMonth
    Models/       SwiftData models + PicnicStore container
  Features/<Name>/  one folder per feature. Each starts with a stub view
  Resources/      Info.plist, Assets.xcassets, bundled fonts (OFL)
```

## Conventions

- Inject shared objects through the environment: `@Environment(AppState.self)`, `@Environment(PhotoLibraryService.self)`, `@Environment(\.modelContext)`.
- Use the design tokens (`PicnicColor`, `PicnicFont`, `Motion`, `Haptics`) instead of raw values.
- Keep each feature inside its own `Features/<Name>` folder. Add shared code to `Core` or `DesignSystem` only when more than one feature needs it.
- Conventional commits.

## Fonts

Instrument Serif and Instrument Sans are bundled under the SIL Open Font License 1.1 (see `Picnic/Resources/Fonts/OFL-*.txt`).
