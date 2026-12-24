# Picnic (iOS)

**Sort your life out, one swipe at a time.**

Picnic is a calm, native SwiftUI photo library cleaner for iPhone, inspired by [Picnic](https://picnic.photos). It turns cleaning up your camera roll into a quick daily game: swipe right to keep a photo, swipe left to archive it, and empty the Archive when you're ready to free the space. Everything happens on your iPhone. There are no ads, no swipe caps, no paywall and no tracking, and every feature, albums and Compare included, is free.

Its other headline feature is **Shrink**, a whole tab that finds the videos eating your storage and re-encodes them into much smaller copies, one at a time or in a batch, so you can free gigabytes without losing a memory.

It has a dark, editorial look (near-black, acid lime, violet glows, a serif for the big moments) and a set of on-device smart features: auto-built cleanup decks, a Best Shot picker, search by what's in a photo, face grouping, a trip map, shareable cards, slideshow reels, a growing garden with achievements, Siri shortcuts and an in-app updater for LiveContainer.

- iOS 17+, iPhone only, portrait. SwiftUI, SwiftData, PhotoKit, Vision, AVFoundation, MapKit, App Intents.
- No third-party dependencies.
- Bundle ID `com.aryanwf.picnic`, URL scheme `picnic://`.

## Contents

- [Features](#features)
  - [Shrink videos](#shrink-videos)
  - [Where your space goes](#where-your-space-goes)
  - [Keep only edits](#keep-only-edits)
  - [Core features](#core-features)
  - [Beyond the basics](#beyond-the-basics)
- [Design system: "Midnight Picnic"](#design-system-midnight-picnic)
- [Privacy](#privacy)
- [Requirements](#requirements)
- [Install](#install)
- [Building](#building)
- [CI and releases](#ci-and-releases)
- [Project structure](#project-structure)
- [Known limitations](#known-limitations)
- [Fonts and licenses](#fonts-and-licenses)

## Features

The app has four tabs: **Today** (the daily basket, this week's count, space freed, goal ring, On This Day and quick decks), **Explore** (Smart Stacks, Search, Memory Map, People, the Edited photos tool, months and albums), **Shrink** (your biggest videos and Live Photos and how much shrinking them frees) and **Me** (Garden, stats, where your space goes, achievements, creative tools and Settings). Any deck opens in the full-screen swiper.

### Shrink videos

Videos are usually the biggest thing in a camera roll, and most of them are far larger than they need to be. The **Shrink** tab (between Explore and Me, `picnic://tab/shrink`) makes them smaller without deleting anything.

- **How much you could free.** A big "You could free ≈ X GB" estimate across every video that hasn't been shrunk yet, at the recommended *1080p HEVC* preset, with the number of videos, your library's total video storage, a ring showing the share shrinking would free, and a running **Freed by shrinking** total.
- **Biggest wins.** A carousel of large cards for the videos with the biggest estimated savings: thumbnail, duration, 4K / 60 fps / HDR / Slo-mo / iCloud badges, current size → estimated size, and a one-tap **Shrink**. **Shrink all** sends every video that would save more than 50 MB to a batch. A second row shows this month's recordings worth shrinking.
- **All videos**, sorted by saving, size, date or duration and filtered to 4K, 60 fps, HDR or slo-mo, paged 40 at a time. **Select** picks several for one batch.
- **Custom shrinks.** Tapping any video opens its own screen: preview, *1080p HEVC*, *720p* (H.264, because AVFoundation has no HEVC 720p preset) or *Original size HEVC* with the estimated saving for each, and an optional two-thumb trim.
- **Batch runs.** One preset for the whole batch, then the videos are shrunk one after another with per-video and overall progress and a freed counter that ticks up as each one finishes. Cancel stops the current export and skips the rest. A failure moves on to the next video, and the summary at the end ("Saved X GB across N videos") lists what failed and why, with one decision for the originals: **Archive originals** (they go to the Archive; nothing is deleted until you empty it) or **Keep both**. The screen stays on during a run.
- **Safe copies.** Every copy, single or batch, goes through the same pipeline: it's saved as a new asset with the original's date, location and favorite flag, marked as kept and linked to its original (with the bytes it saved), and the original counts as reviewed. Already-shrunk copies and their originals are left out of the tab, so nothing gets shrunk twice.
- **Edge cases.** Free space is checked before every export (the temporary file, the copy Photos imports and, for iCloud-only videos, the download), and a batch warns up front when it won't all fit. iCloud-only videos show a cloud badge and download progress. There are states for no photo access, limited access, no videos and "All tidy 🎉".
- **Fast on big libraries.** Estimates come from each video's file sizes, duration and pixel size, measured off the main thread and cached per video until it changes. No video is opened to estimate it. Frame rate, HDR and iCloud state are read from the local file's video track (never downloading) for the 300 largest videos in the background.
- **Live Photos.** A Live Photo is a photo plus a ~3 s video, often 10–15 MB together. The tab's **Live Photos** section shows what shrinking them would free, the biggest few, **See all** (sorted by estimated saving) and **Shrink all** with one mode for the whole batch:
  - **Still only** keeps the photo byte for byte (the edited version if you edited it, so your edit stays the visible image) and drops the motion. It's saved as a new, non-Live photo, and the saving is about the size of the motion.
  - **Keep motion, compress** rebuilds a smaller Live Photo: the photo is re-encoded to HEIC at quality 0.8 with all of its EXIF, GPS, orientation and HDR gain map, and the motion is re-encoded to HEVC at about 3 Mbit/s with its audio and date/location metadata. Both files get one new content identifier (`{MakerApple}["17"]` in the HEIC, `com.apple.quicktime.content.identifier` plus a `com.apple.quicktime.still-image-time` track in the movie), so Photos pairs them into a Live Photo again. If Photos ever turns down the HEIC pair, the photo is written again as JPEG and saved once more.

  Tapping a Live Photo builds a preview copy first, with exact before/after sizes and, for Keep motion, a zoomable before/after of the photo; nothing is saved until you tap **Save copy**. Copies keep date, location, albums, favorite and hidden state, are named `Picnic-Live-<UUID>` (so they never show up as candidates again), are marked as kept and linked to the original, and count toward **Freed by shrinking**. Batches use the same queue, summary and **Archive originals / Keep both** decision as videos. Face tags, Loop and Bounce effects and edit history are Photos-only data and stay with the original. iCloud-only Live Photos download first with progress, and free space is checked before each one.
- **Badge.** The tab shows how many videos would each free more than 50 MB, capped at 9+. Turn it off in Settings → Shrink → Show Shrink badge. Today shows a quiet "Your videos could free ≈ X → Shrink" card when it's worth it, Me shows what shrinking has freed, and Siri knows "Shrink my videos in Picnic".

### Where your space goes

Before picking what to shrink, the **Storage** screen shows what the library is made of. Open it from the "Where your space goes" card in Me, the link under the Shrink hero or `picnic://storage`.

- **By type.** A stacked bar and one row per category, each with its size, item count and share: **Live Photo motion** (the paired video, with the average per Live Photo), **Videos**, **Photos · HEIC**, **Photos · JPEG & PNG**, **RAW & ProRAW**, **Edit originals** (the untouched original Photos keeps for every edited photo), **Screenshots**, **Burst extras** (burst frames that aren't the pick) and **Other** (edit data, audio and unknown types).
- **Counted per file.** Every `PHAssetResource` lands in exactly one row, so a Live Photo's still and its motion are separate, and an edited photo's original `.photo` counts as an edit original while its rendered version counts under Photos. Screenshots and burst extras take all of their stills.
- **Drill in.** Tap a row for its items as a grid, largest first, with the bytes each adds to that row. Thumbnails are requested opportunistically, never downloaded from iCloud, and cancelled when they scroll off. Tap a photo to sort the rest of the list in the swiper. Videos get a **Shrink videos** button and Live Photo motion a **Shrink Live Photos** button (both open the Shrink tab, which has a Live Photos section), screenshots a **Review screenshots** button and edit originals a **Keep only edits** button (it opens the Edited photos explanation screen in Explore, never the review directly).
- **iPhone vs iCloud.** Bytes on this iPhone, only in iCloud, and unknown, from each file's `locallyAvailable` flag where iOS has it. It's labelled as an estimate.
- **Biggest months** (tap one to sort it) and the **20 largest items**.
- **Most Compatible tip.** When many recent camera-style photos (camera-sized `IMG_####.JPG` files from the last two years) are JPEGs, a tip suggests switching to High Efficiency in Settings › Camera › Formats.
- **Fast and honest.** Measuring reads metadata only, never the photos, on a background actor with four parallel readers and a "Measuring… 42%" progress line. Results are cached on disk per asset with its modification date and PhotoKit's persistent change token, so later visits only read new or changed items, and an unchanged library isn't read at all. `fileSize` and `locallyAvailable` aren't public API, so each read checks `responds(to:)` first and a missing key counts as unknown. The screen also says that the totals won't match Settings › iPhone Storage exactly, and that hidden items and Recently Deleted aren't counted.

### Keep only edits

When you edit a photo, Apple Photos keeps the untouched original next to the edited render so you can revert, and the photo can take nearly twice the space. **Explore → Tools → Edited photos** lets you keep only the edit. It's a separate, explained flow on purpose: it isn't in the Shrink tab, the swiper, the basket, any one-tap action or Siri.

- **Explanation first.** The entry opens a screen that says what happens and what can't be kept, before anything is scanned.
- **Finding them.** Assets are filtered on `hasAdjustments` first, then only edited ones have their resources read off the main thread: a photo qualifies when it has adjustment data, a rendered full-size photo and the original photo. The saving is everything except the render (the original plus the adjustment data). Verdicts are cached per photo until it changes. Sizes are read only when the resource answers to `fileSize`, so the private key can never crash the app. Flattened copies, originals that already have one and anything in the Archive are left out.
- **Photos only, for now.** Edited Live Photos (the motion would be lost), edited videos and RAW + JPEG pairs (the RAW would be lost) are counted and left as they are.
- **Review.** A grid of edited photos with each one's saving and an Edited / Original switch for the whole grid. Long-press (or the VoiceOver action) opens a big compare view: side by side, or one at a time, with the sizes. Nothing is selected to begin with. **Select all** asks for a second confirmation.
- **Confirm.** A sheet says plainly: "The edit becomes permanent. You won't be able to revert to the original in Photos. Originals go to the Archive; nothing is deleted until you empty it." Confirming takes a deliberate **press and hold** (about 1.6 s, with a filling bar); VoiceOver users double-tap the clearly labelled button. One calm line notes that Photos-only extras (face tags, edit history, Live effects) aren't kept.
- **Saving.** One photo at a time: free space is checked, the `.fullSizePhoto` render is written out with `PHAssetResourceManager` (downloading from iCloud with progress if needed) and checked to be a readable image, then saved as a new photo (`PHAssetCreationRequest`, `.photo` resource, named `Picnic-Edit-<original name>`) with the original's date, location, favorite and hidden state, in the same albums. Only once Photos confirms the new copy is it marked kept and linked to its original (`AssetRecord.flattenedFromAssetID`, an optional field so existing stores migrate lightweight), and only then does the original go to Picnic's Archive. The feature never deletes anything; emptying the Archive (with the system confirmation, then Recently Deleted) is still the only way anything leaves the library. Running out of space stops the run safely.
- **Summary and Undo.** "Saved ≈ X across N photos", what was left as it was and why, **Review in Archive**, and **Undo**: the run's new copies go to the Archive and the originals come back, as long as the originals are still there. The last run's Undo is also offered on the explanation screen later.
- **Access.** It needs full photo access (so copies can join the original's albums). Limited access gets a calm explanation and a Settings button.

### Core features

| Feature | How it works here |
|---|---|
| **Swipe to sort** | Full-screen cards with drag rotation, KEEP / ARCHIVE / LATER stamps and an edge glow that grows with the drag. Right keeps, left archives, up means "Maybe later". A glass action dock mirrors the gestures. Videos and Live Photos are swipeable too, and play inline on the top card. |
| **Archive and one-tap cleanup** | Left swipes collect in the Archive (a sheet from the Today toolbar). Restore single items or a multi-selection, or tap **Empty Archive**. Deletion goes through the system PhotoKit confirmation, so items land in Recently Deleted for 30 days. The Archive is stored in SwiftData and survives app kills. |
| **Undo** | Multi-level undo for swipes and favorite toggles. Nothing is deleted until you empty the Archive and confirm. |
| **Favorite sync** | Double-tap a card for a heart burst. The favorite flag is written to Apple Photos. |
| **Sort into albums** | Long-press a card (or use the dock) to add it to an existing or new Photos album. |
| **Compare** | Similar shots side by side, four per page, with pinch-zoom and pan synced across tiles. Tap the ones to keep and the rest go to the Archive. Opened from Best Shot. |
| **Sources** | Shuffle (random memories), On This Day, months with a "% sorted" ring (grouped by year on Explore), Screenshots, and Photos albums and smart albums. |
| **Storage saved and session summary** | A running "Freed" total, plus an end-of-session screen with kept / archived / favorited counts, bytes ready to free, and a light confetti shower when you finish a whole deck (Settings → Feel → Confetti for finished decks). |
| **Stats** | Photos sorted, space freed, the Archive size, sessions, the keep / archive ratio and a photos-sorted-per-day chart over 7, 30 or 90 days. There are no streaks: skipping a day costs nothing. |
| **Daily reminder** | A daily goal (10, 25, 50 or 100 photos) and an optional notification at a time you pick. |
| **Onboarding "years in photos"** | Welcome, privacy promise, photo access (with a limited-access path), an animated per-year reveal of your library, then the daily ritual setup. |

There are no swipe caps, ads, subscriptions or tracking.

### Beyond the basics

All of these run on the device. Vision work happens in a background engine (`Core/Analysis/AnalysisEngine.swift`) that walks the library newest first while the app is open, slows down in Low Power Mode or when the phone gets warm, resumes where it stopped, and can be turned off in Settings → Smart Stacks.

- **Smart Stacks** (Explore). Seven ready-made cleanup decks, each with a count and an estimated saving:
  - **Near-duplicates**: Vision feature prints compared in time order. Shots up to 5 minutes apart join a group when their distance is ≤ 0.42 (≤ 0.55 for bursts within 8 s).
  - **Blurry**: Laplacian variance under 60 on a 512 px grayscale thumbnail.
  - **Old screenshots**: screenshots older than 30 days.
  - **Receipts & documents**: OCR text density plus document-like Vision labels.
  - **Pocket shots**: average luminance under 0.09 or grayscale contrast under 7.
  - **Giant videos**: videos of 150 MB or more, largest first.
  - **Live Photo bursts**: burst photos and runs of three or more Live Photos taken within 4 s of each other.
- **Best Shot**. Every near-duplicate group opens a ranked view. The score combines sharpness (weight 0.5), the best face capture quality when there are faces (0.3) and Vision's aesthetics score on iOS 18+ (0.35), normalized over whichever signals exist. The top shot gets a crown. **Keep best, archive N** (button or swipe up on the photo) keeps your pick and archives the rest. You can pick another shot, open Compare, or mark the group "Not look-alikes".
- **Search ("Swipe by vibe")**. Type "dog", "beach 2021", "snow december", "receipt" or "screenshots 2020". The query is matched against Vision classification labels (with a small synonym table), OCR text and capture dates, and the results become a deck ("Sort these"). Suggested chips come from labels that actually occur in your library.
- **People** (opt-in, off by default). Faces are detected, cropped and given their own feature prints, then grouped with a simple leader-clustering pass. A cluster becomes a person once it has three or more faces. Name someone once, sort their photos as a deck, and long-press a photo to remove it ("Not them") so it isn't regrouped.
- **Memory Map**. Located photos clustered into pins on a MapKit map. Pins turn lime once their photos are sorted. Home is the most common ~11 km grid cell (night-time photos preferred). A **trip** is a run of at least six photos taken more than 80 km from home, with no gap over 48 hours. Trips get place names through reverse geocoding ("Lisbon, May 2023"), and each trip page offers **Swipe this trip**, a Rewind and a Keepsake.
- **Picnic Basket**. A fixed daily deck of about 20 undecided photos: some from On This Day, a few old screenshots, a chunk of one random month and random memories to fill. The same day always gives the same mix. It's the hero card on Today, and finishing baskets counts toward an achievement.
- **Keepsake cards**. Polaroid (1 photo), Collage (4), Film strip (4) and Year in photos (9) templates, an optional instant-film look (`CIPhotoEffectInstant` plus vignette) and a caption. Rendered at 1080 px wide with `ImageRenderer`, then shared with `ShareLink` or saved to Photos.
- **Rewind**. A 9:16 1080×1920 slideshow of up to 20 photos (a trip, the photos you kept this month or your favorites), 1.5 s each with Ken Burns pans and 0.3 s cross-fades, plus an optional serif title card. It's written frame by frame with `AVAssetWriter` (H.264, 30 fps, no audio), then shared or saved to Photos.
- **Garden of Memories and achievements** (Me). A procedural night meadow drawn with `Canvas`. Sorted photos make it lusher, finished months and sorting plant flowers, freed gigabytes grow trees and unlocked achievements add fireflies. There are 11 achievements (First Bite, Century, Thousand Club, Screenshot Slayer, Gigabyte Gardener, 10 GB Club, Month Master, Season Sweeper, Decade Diver, Basket Regular, Heart Collector) with progress rings and an unlock toast.
- **Video autoplay in the swiper**. When a video reaches the top of the deck it plays right in the card, muted and looping, with a glass mute button (remembered app-wide), play/pause, a thin position bar and a small ring while an iCloud video downloads. The next two videos are fetched ahead so they start instantly, and only one plays at a time. Tap still opens full screen, which continues from the same moment. Live Photos play their motion once. Settings → Swiping → Autoplay videos: On, On Wi-Fi only (no iCloud downloads on cellular or in Low Data Mode) or Off.
- **File sizes everywhere**. The top swipe card shows a glass size pill above the date ("4.2 MB · Live"), and so do the full-screen viewer and the Best Shot hero. Duplicate, Best Shot, Compare and Archive thumbnails get a small caption. Sizes are what deleting frees: every resource counts, so a Live Photo includes its video and an edited photo includes its original. They are computed off the main thread, cached by asset ID, fetched ahead for the next cards and saved to the asset's record. Every size in the app uses one format: megabytes with one decimal, then gigabytes from 1 GB ("1.23 GB"). Turn the pills off in Settings → Swiping → Show file sizes.
- **Gentle Mode** (Settings → Feel). A calmer app for anyone who finds it overwhelming: cross-fades instead of throws and springs, no card rotation, no confetti, a static background and garden, and a muted swiper glow. It behaves like the system Reduce Motion setting, which Picnic also respects. The swiper has VoiceOver custom actions (Keep, Archive, Maybe later, Favorite, Add to album, Undo, View full screen, plus Play/Pause and Mute/Unmute on videos), and text uses Dynamic Type through `Font.custom(_:size:relativeTo:)`.
- **Siri and Shortcuts**. Four App Intents with Siri phrases: **Start a Picnic** (opens today's basket, or On This Day as a fallback), **Shuffle My Photos**, **Shrink My Videos** (opens the Shrink tab), and **How Much Space Have I Freed**, which answers without opening the app (space freed, cleanups, what shrinking saved, what's waiting in the Archive). Deep links also work: `picnic://deck/onThisDay`, `picnic://deck/shuffle`, `picnic://deck/screenshots`, `picnic://deck/month/2021-07`, `picnic://deck/album/<id>`, `picnic://archive`, `picnic://settings`, `picnic://storage` and `picnic://tab/<today|explore|shrink|me>`.
- **In-app self-update** (Settings → Updates). No account or token needed: Picnic checks this public repo's rolling `latest` release at launch (at most every 6 hours) and shows a banner when a newer build exists. Inside LiveContainer it downloads the IPA, verifies its size and SHA-256, unpacks and validates it, swaps it in for the running bundle with rollback, and hands off to LiveContainer, which re-signs it. Any failure gets a diagnostics screen and fallbacks. See [docs/SELF_UPDATE.md](docs/SELF_UPDATE.md).

## Design system: "Midnight Picnic"

The design system lives in `Picnic/DesignSystem`. Features use these tokens instead of raw values.

- **Colors** (`PicnicColor`): dark-first, with light variants. Background `#0A0A0A` / `#FCFCF8`, surface `#16151A`, white hairlines and glass at 8–10%. Accents: **lime `#DAFF1D`** for the brand and CTAs, keep `#44FD4D`, archive `#F6677E`, favorite `#F7B4D4` and album `#AF78F5`. Glows: violet `#7438FF`, deep aubergine `#10002E` / `#200849` and orchid `#E89EFA`. Appearance can be Dark (default), Light or Auto.
- **Type** (`PicnicFont`): Instrument Serif (regular and italic) for big display moments and numbers like "3.2 GB", and Instrument Sans for UI. Both scale with Dynamic Type. Counters use monospaced digits and numeric-text transitions. The wordmark is lowercase "picnic" in Instrument Sans SemiBold.
- **Surfaces**: glass cards and capsules (`GlassCard`, `.glassCard()`, `.glassCapsule()`) over `.ultraThinMaterial`. `PicnicBackground` draws a slowly drifting `MeshGradient` on iOS 18 and radial blobs on iOS 17. In the swiper it is tinted by the current photo's average color (`CIAreaAverage`).
- **Metrics**: spacing 4/8/12/16/24/32/48 pt with a 20 pt screen margin. Radii 12/20/24 pt, and 28 pt for photo cards.
- **Motion** (`Motion`): "springy, tactile, celebratory, never slow". Card spring response 0.35 / damping 0.72, ±12° card rotation, and the next card scales from 0.94. `withPicnicAnimation`, `.picnicAnimation`, `.picnicTransition` and `ReduceMotionReader` fall back to a 0.2 s fade when Reduce Motion or Gentle Mode is on.
- **Haptics** (`Haptics`): a light tick at the swipe threshold, success on commit, selection on undo. All of it can be switched off in Settings.
- **Components**: primary (lime) and secondary buttons, icon and chip buttons, `BigNumberHeader`, `ProgressRing`, `SectionHeader` and `Wordmark`.

## Privacy

- **Your photos never leave the iPhone.** Sorting, Vision analysis (labels, OCR, blur, faces, feature prints), clustering, search, rendering and video encoding all run locally. Results are stored in Picnic's SwiftData store and `UserDefaults` in its own container.
- There are no analytics, ads, trackers, accounts or servers of our own.
- Face grouping is opt-in. Names and face data stay on the device.
- Deleting is always a two-step, system-confirmed action, and deleted items stay in Recently Deleted for 30 days.
- The network is touched only in these cases:
  - **Self-update**: anonymous downloads of `version.json` and the IPA from this repo's public release links on `github.com` and GitHub's storage host. Nothing identifies you beyond your IP address. If you add the optional token, checks go to `api.github.com` with it instead. The token is only ever sent to `api.github.com`, is dropped when GitHub redirects to storage, is kept in the Keychain on this device only and never appears in logs or diagnostics.
  - **Reverse geocoding** with Apple's `CLGeocoder` for Memory Map trip names and the info sheet's place line. This sends a coordinate to Apple. Results are cached and rate-limited.
  - **iCloud Photos downloads** that iOS performs when you open a full-resolution photo, a video autoplays in the swiper (not on cellular with "On Wi-Fi only"), you shrink a video or Live Photo or you keep only the edit of a photo that is only in iCloud. Background analysis never downloads, so iCloud-only photos are skipped.

## Requirements

- An iPhone on **iOS 17.0 or later**. A few extras need iOS 18 (aesthetics scores in Best Shot, the mesh-gradient background). On iOS 17 they quietly fall back.
- Full photo library access is recommended. Limited access works, but only on the photos you picked.
- To install: a sideloading tool (LiveContainer, AltStore or SideStore). In-app updates need **LiveContainer**.
- To build: GitHub Actions on a macOS runner. No local Mac setup is required (see [Building](#building)).

## Install

1. Download **`Picnic.ipa`** directly: <https://github.com/aryanwf/picnic-ios/releases/download/latest/Picnic.ipa>. The repo is public, so no GitHub account is needed. The link always points to the newest build of the rolling [`latest` release](https://github.com/aryanwf/picnic-ios/releases/tag/latest). From a terminal: `curl -LO https://github.com/aryanwf/picnic-ios/releases/download/latest/Picnic.ipa`.
2. Sideload it. The IPA is **unsigned**, so the tool you install it with signs it:
   - **LiveContainer (recommended)**: open LiveContainer, tap **+**, pick `Picnic.ipa` (or paste the direct link above into its install-from-URL option), then tap Picnic in the list. LiveContainer patches and signs it on the first launch. This is the only setup where the in-app updater can replace the app in place.
   - **AltStore / SideStore**: open the IPA with AltStore or SideStore (My Apps → **+**). It signs the app with your Apple ID. Free accounts have to refresh every 7 days. In-app updates can check and download, but you install new builds again through the store.
3. Grant photo access during onboarding.
4. That's it: Picnic checks for updates on its own. A GitHub token in **Me → Settings → Updates** is optional and only routes checks through the GitHub API (see [docs/SELF_UPDATE.md](docs/SELF_UPDATE.md#1-optional-create-a-github-token)).

## Building

The app is built **only in CI** (`.github/workflows/build.yml` on `macos-latest`). There is no checked-in Xcode project and no local build step is assumed.

1. **XcodeGen** generates `Picnic.xcodeproj` from [`project.yml`](project.yml). It defines one iOS application target, `Picnic`, with deployment target 17.0, iPhone only, Swift 5 with minimal strict concurrency, `Picnic/Resources/Info.plist`, and the `AppIcon` and `AccentColor` assets. The `.xcodeproj` is in `.gitignore`.
2. **Unsigned `xcodebuild`**: `xcodebuild build -scheme Picnic -configuration Release -destination 'generic/platform=iOS'` with `CODE_SIGNING_ALLOWED=NO`, `CODE_SIGNING_REQUIRED=NO` and `CODE_SIGN_IDENTITY=""`. No certificates or provisioning profiles are involved. Signing is left to the sideloading tool.
3. **Packaging**: `Picnic.app` from `Release-iphoneos` is copied into `Payload/` and zipped as `Picnic.ipa`. CI prints the bundle's version, build and bundle ID as a sanity check.

**Versioning:**

- The marketing version (`CFBundleShortVersionString`, what LiveContainer shows) is **computed automatically from the [conventional commits](https://www.conventionalcommits.org/)** by [`scripts/next-version.py`](scripts/next-version.py). It starts from the highest `vX.Y.Z` tag reachable from the commit and looks at the commits since then:
  - a breaking change (`feat!:`, `fix(scope)!:` or a `BREAKING CHANGE:` footer) bumps the **major** version (`1.4.2` → `2.0.0`),
  - otherwise any `feat` bumps the **minor** version (`1.4.2` → `1.5.0`),
  - otherwise (`fix`, `perf`, `refactor`, `docs`, `ci`, anything) it bumps the **patch** version (`1.4.2` → `1.4.3`).
  
  A push therefore bumps the version once, however many commits it contains. Don't bump anything by hand. To force a version, push an annotated `vX.Y.Z` tag on a `main` commit and the next push counts from it.
- **Baseline:** `v1.0.0` was tagged on `b0725b7`, the commit that published build 30 (the last build before automatic versioning), so versioning starts there instead of counting the whole history. The [`VERSION`](VERSION) file is only a fallback for a clone with no `v*` tags (the version is then used as is). It isn't bumped anymore.
- The build number (`CFBundleVersion`) is the GitHub Actions **run number**, so every run gets a higher build.
- Both are passed to `xcodebuild` as `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, overriding the placeholder values in `project.yml`. CI fails the build if the built `Info.plist` doesn't carry them.
- Re-running a `main` run whose commit is already tagged reuses that tag's version.
- The updater compares the semantic version first and then the build number, so `1.1.0 (31)` is newer than `1.0.0 (30)`.

Run `python3 scripts/next-version.py --notes notes.md` locally to see the next version and its notes.

If you do have a Mac, the same steps work locally: `brew install xcodegen && xcodegen && open Picnic.xcodeproj`.

## CI and releases

The workflow runs on pushes to `main`, on pull requests against `main` and on manual dispatch. Every run builds the IPA and uploads it as a workflow artifact named `Picnic-<version>-<build>`. On failure the build log is uploaded instead.

A separate job, **Verify shrink metadata round-trip**, compiles the app's own platform-neutral files into macOS command-line checks and runs them on real files. `scripts/shrink-metadata-check` exports test videos through `ShrinkMetadata.swift` and checks date, location and orientation survive. `scripts/live-photo-check` builds an iPhone-like HEIC + MOV pair, rebuilds it through `LivePhotoBuilder.swift` exactly as "Keep motion, compress" does, and fails unless both files carry the same new content identifier, the movie has its still-image-time track at the still's moment, and the photo's EXIF date, GPS and orientation are kept.

**PR builds never publish.** They compute the version that merging would produce and show it, with the notes, in the run summary ("Would publish Picnic X.Y.Z (n)"). Only a push to `main` tags and publishes. Pushes to `main` share one concurrency group (`publish-main`) and run one at a time, so two pushes never get the same version. CI only pushes tags, never commits.

After a successful build on `main`:

1. The annotated tag **`vX.Y.Z`** is pushed on the commit.
2. A permanent **`vX.Y.Z` release** is created with `Picnic-X.Y.Z.ipa` and the grouped notes. It's never marked as GitHub's latest release.

Then the rolling `latest` release is updated as before:

1. The `latest` tag is force-moved to the pushed commit. The **rolling `latest` release** is created if it doesn't exist.
2. The old release assets are deleted.
3. **`Picnic.ipa` is uploaded first.**
4. The workflow reads the new asset's API URL, size and SHA-256, and only then **uploads `version.json`**. So a manifest never points at an IPA that isn't there yet.
5. The release title becomes `Picnic <version> (<build>)`, and its notes are the grouped changelog.

**Release notes** come from the commits since the previous `v*` tag, grouped into `### ✨ Features` (`feat`), `### 🐛 Fixes` (`fix`), `### ⚡ Performance` (`perf`) and `### Other` (`refactor`, `build`, non-conventional subjects, ...). `ci`, `chore` and `docs` commits are left out unless they're breaking. Each item reads `- **scope:** description`. There is no `CHANGELOG.md`: the [releases page](https://github.com/aryanwf/picnic-ios/releases) is the changelog.

Between steps 2 and 4 the release briefly has no manifest or no IPA. The updater reports that as "Release is still publishing" and asks you to try again in a minute.

`version.json` schema:

| Key | Type | Meaning |
|---|---|---|
| `version` | string | Semantic version computed from the commits, e.g. `"1.1.0"`. |
| `build` | number | Run number, e.g. `19`. |
| `versionString` | string | `"1.0.0 (19)"`, shown in the app. |
| `notes` | string | The grouped changelog as markdown (`### ✨ Features\n- **scope:** ...`). |
| `size` | number | IPA size in bytes. |
| `sha256` | string | Lowercase hex SHA-256 of the IPA. |
| `bundleID` | string | `"com.aryanwf.picnic"`. |
| `ipaURL` | string | Public direct download URL of the IPA (no auth). Used by the updater without a token and by the fallbacks. |
| `ipaAssetAPIURL` | string | REST API URL of the IPA asset (used only with the optional token). |
| `publishedAt` | string | ISO 8601 UTC timestamp. |
| `commit` | string | Full commit SHA. |

```json
{
  "version": "1.1.0",
  "build": 31,
  "versionString": "1.1.0 (31)",
  "notes": "### ✨ Features\n- **update:** render grouped release notes as markdown",
  "size": 3126669,
  "sha256": "1a80c134630ec1b7b176d46abf7f3830b32eaa09c26403a8a04d05263ca084f0",
  "bundleID": "com.aryanwf.picnic",
  "ipaURL": "https://github.com/aryanwf/picnic-ios/releases/download/latest/Picnic.ipa",
  "ipaAssetAPIURL": "https://api.github.com/repos/aryanwf/picnic-ios/releases/assets/911729016",
  "publishedAt": "2026-12-20T17:20:56Z",
  "commit": "48ba693a3e409688b572e5f6bab4744648c4579a"
}
```

The app requires `version`, `build`, `size` and `sha256`. It also accepts `build` and `size` as strings. The other keys are optional.

## Project structure

```
.
├── .github/workflows/build.yml   CI: XcodeGen, unsigned build, IPA, rolling "latest" release
├── VERSION                       baseline version, used only when there are no v* tags
├── scripts/next-version.py       next semantic version + grouped notes from conventional commits
├── project.yml                   XcodeGen spec (the .xcodeproj is generated, not committed)
├── docs/
│   └── SELF_UPDATE.md            how the in-app updater works
└── Picnic/
    ├── App/                      PicnicApp, AppState (navigation + deep links), RootView, MainTabView
    ├── Core/
    │   ├── Analysis/             AnalysisEngine (actor), ImageAnalyzer (Vision/Core Image), clustering,
    │   │                         thresholds, Best Shot scoring, snapshot, writer, monitor, launch driver
    │   ├── Network/              NetworkMonitor (NWPathMonitor, for Wi-Fi-only autoplay)
    │   ├── Models/               SwiftData models, enums, PicnicStore container + common queries
    │   ├── Photos/               PhotoLibraryService (PhotoKit), DeckSource, YearMonth
    │   ├── Settings/             AppSettings (UserDefaults keys), AppearanceMode
    │   └── Update/               self-updater: config, GitHub client, downloader, SHA-256, ZIP reader,
    │                             LiveContainer environment, bundle installer, manager, log, diagnostics
    ├── DesignSystem/
    │   ├── Tokens/               PicnicColor, PicnicFont, Spacing/Radius
    │   ├── Components/           buttons, glass cards, background, big numbers, rings
    │   ├── Motion/               springs + Reduce Motion / Gentle Mode helpers
    │   └── Haptics/
    ├── Features/
    │   ├── Today/  Explore/  Me/            tabs (Shrink lives in VideoShrink/, its Live Photos section in LivePhotoShrink/)
    │   ├── Swiper/                          card deck, inline video autoplay, album picker, info sheet, zoom, heart burst
    │   ├── Archive/  SessionSummary/  Compare/  Albums/
    │   ├── Onboarding/  Settings/  Stats/
    │   ├── SmartStacks/  Search/  People/  MemoryMap/  Basket/
    │   ├── Keepsake/  Rewind/  VideoShrink/  LivePhotoShrink/  Garden/
    │   ├── Storage/                         "Where your space goes": per-resource measurer (actor + disk cache), breakdown, grids
    │   ├── Flatten/                         "Keep only edits": scan, review, hold-to-confirm, save, undo
    │   ├── Intents/                         App Intents + router
    │   └── Update/                          banner, update sheet, failure screen, log view
    └── Resources/                Info.plist, Assets.xcassets, bundled fonts (OFL)
```

Conventions:

- Shared objects are injected through the environment: `@Environment(AppState.self)`, `@Environment(PhotoLibraryService.self)` and `@Environment(\.modelContext)`.
- Features use the design tokens instead of raw values.
- Each feature stays in its own `Features/<Name>` folder. Code moves to `Core` or `DesignSystem` only when more than one feature needs it.
- Commits follow Conventional Commits.

## Known limitations

- **Not tested on a device yet.** Everything is built in CI only, with no unit or UI tests. Expect rough edges, especially in PhotoKit permission flows, large libraries, the LiveContainer update path and performance on older phones.
- **Rebuilt Live Photos are verified in CI, not on a phone.** CI proves the rebuilt HEIC and MOV carry matching identifiers and the still-image-time track, but whether Photos joins them is only known on a device. If Photos refuses the pair, nothing is saved and the run lists it as failed; Still only doesn't depend on pairing.
- **The thresholds are heuristics.** Blur (Laplacian variance < 60), dark or uniform frames, near-duplicate distances (0.42 / 0.55), face clustering (0.62, at least 3 faces), the giant-video size (150 MB) and trip detection (80 km, 48 h, at least 6 photos) are first guesses that haven't been tuned on real libraries. They live in `AnalysisThresholds` and `TripDetector` and are easy to change.
- **Analysis runs only while Picnic is open.** There is no `BGProcessingTask`. A big library takes a while to index, and the onboarding and Settings copy that says "while charging" overstates it. iCloud-only photos that have no local copy are skipped.
- **Best Shot doesn't check for open eyes.** It uses sharpness, face capture quality and (iOS 18+) aesthetics. Without iOS 18 the aesthetics signal is missing.
- **People is a simple heuristic**, built on generic feature prints of face crops rather than a face-recognition model. Expect split and merged clusters. Use "Not them" and renaming to fix them.
- **"Maybe later" is always available** as a swipe up. The Gentle Mode footer in Settings suggests it is part of Gentle Mode, but Gentle Mode only changes motion and color.
- **Not built yet**: Home and Lock Screen widgets, Live Activities, Spotlight indexing and music in Rewind reels.
- **Self-update works only in LiveContainer**, in its full-screen (non-multitask) mode. It needs no GitHub token. The first launch after an update must be a tap in LiveContainer's list. See [docs/SELF_UPDATE.md](docs/SELF_UPDATE.md).
- **Sideloading caveats**: AltStore and SideStore free-account signing expires after 7 days. The App Intents phrases rely on the system picking up the app's metadata, which can be unreliable for sideloaded apps.
- **The data store isn't shared** through an App Group, so there are no extensions or widgets. If SwiftData can't open the on-disk store, Picnic falls back to an in-memory store for that launch (progress isn't saved).

## Fonts and licenses

Instrument Serif and Instrument Sans are bundled under the SIL Open Font License 1.1 (see `Picnic/Resources/Fonts/OFL-*.txt` and Settings → Acknowledgements).

This is an independent personal project with no affiliation to Picnic Ventures Ltd. "Picnic" and picnic.photos belong to their respective owners.
