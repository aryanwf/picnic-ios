# In-app self-update

Picnic can update itself from the rolling `latest` release of the public [`aryanwf/picnic-ios`](https://github.com/aryanwf/picnic-ios) repo. **No GitHub account or token is needed**: Picnic downloads `version.json` and `Picnic.ipa` straight from the release's public download links. A token is optional and only routes checks through the GitHub API. When it runs inside [LiveContainer](https://github.com/LiveContainer/LiveContainer), it replaces its own app bundle in place and then hands over to LiveContainer, which re-signs the new version. Your data stays where it is.

This document describes exactly what the code in `Picnic/Core/Update` and `Picnic/Features/Update` (plus `Picnic/Features/Settings/UpdateSettingsSection.swift`) does.

- [At a glance](#at-a-glance)
- [1. Optional: create a GitHub token](#1-optional-create-a-github-token)
- [2. Settings → Updates](#2-settings--updates)
- [3. Checking for updates](#3-checking-for-updates)
- [4. The update pipeline](#4-the-update-pipeline)
- [5. Relaunch, and why you must tap Picnic in LiveContainer](#5-relaunch-and-why-you-must-tap-picnic-in-livecontainer)
- [6. Multitask mode is refused](#6-multitask-mode-is-refused)
- [7. When something fails](#7-when-something-fails)
- [8. Troubleshooting](#8-troubleshooting)
- [9. Code map](#9-code-map)

## At a glance

```
check ─▶ download ─▶ verify size + SHA-256 ─▶ unzip ─▶ validate bundle ID / version
      ─▶ locate installed bundle ─▶ copy LCAppInfo.plist (LCPatchRevision = -1)
      ─▶ rename current → .previous, rename new → current (rollback on failure)
      ─▶ relaunch into LiveContainer's app list ─▶ you tap Picnic ─▶ LiveContainer re-patches + re-signs
      ─▶ Picnic starts, deletes the leftovers, shows "Updated to x.y.z (n)"
```

| Where Picnic runs | Check and notify | Install in place |
|---|---|---|
| LiveContainer, full screen | Yes | **Yes** |
| LiveContainer, multitask window | Yes | No: refused before anything is downloaded ([§6](#6-multitask-mode-is-refused)) |
| AltStore / SideStore / anything else | Yes | No: "Not running in LiveContainer". Use the fallbacks ([§7](#7-when-something-fails)) |

## 1. Optional: create a GitHub token

You can skip this section. The repo is public, so Picnic checks for and downloads updates anonymously from:

- `https://github.com/aryanwf/picnic-ios/releases/download/latest/version.json`
- `https://github.com/aryanwf/picnic-ios/releases/download/latest/Picnic.ipa`

Those links don't touch the REST API, so its anonymous limit of 60 requests an hour doesn't apply. A token is only useful if you'd rather go through the API (5,000 requests an hour), for example on a network that shares one IP with many GitHub users. If you want one, use a **fine-grained personal access token** that can only read public repos:

1. Open <https://github.com/settings/personal-access-tokens/new>. Picnic's **Create a token on GitHub** link in Settings opens the same page.
2. **Token name**: anything, e.g. `Picnic updater`.
3. **Expiration**: whatever you're comfortable with. If it expires, Picnic logs a warning and falls back to the public links, so updates keep working.
4. **Repository access**: *Public repositories* (read-only). No permissions are needed.
5. Click **Generate token** and copy it. It starts with `github_pat_`.

The token can't push, can't see private repos and can't change anything.

## 2. Settings → Updates

Open **Me → Settings**. The first two sections are about updates.

**Updates** section:
- Current version (`CFBundleShortVersionString (CFBundleVersion)`), the time of the last check, and a status line (Not checked yet / Checking / Picnic is up to date / Picnic x.y.z (n) is available / the error title plus its message).
- **Update to x.y.z (n)** with the download size, when an update is available. After an install that hasn't been relaunched yet, it reads **Installed - restart LiveContainer to finish** instead.
- **Check for updates** runs a manual check. No token is needed.
- **Check automatically** is on by default.

**GitHub token (optional)** section:
- Without a token it reads *Token: None (not needed)*, with **Add a token** and **Create a token on GitHub**.
- **Add a token** shows the `github_pat_…` field. Paste the token, or tap **Paste from clipboard**, then tap **Save and test**. The token is trimmed, saved to the Keychain and tested right away. The test goes through the API **without** the public fallback, so it really tests the token, and reports "Token works with aryanwf/picnic-ios. Latest build: x.y.z (n)." or the exact error.
- Once saved, the token is shown masked (`github_pat_…a1b2`). You get **Test connection**, **Replace token** and **Remove token**. Removing it switches back to anonymous downloads.
- Storage: the Keychain generic-password item `service = com.aryanwf.picnic.github`, `account = github-token`, accessible *after first unlock, this device only*. It is never written to `UserDefaults`, the update log or the diagnostics report. It is only sent to `api.github.com`.

The third section shows the **LiveContainer** status: *Detected* (green), *Multitask window* or *Not detected*. It also shows the app folder (*Private* or *Shared*) and a **View update log** link.

## 3. Checking for updates

**When:**
- At launch (`UpdateOverlay` → `UpdateManager.onLaunch()`), and each time the app becomes active.
- Only if **Check automatically** is on and the last check was more than **6 hours** ago.
- Manually, from Settings or from the update sheet's **Check for updates** button.

**How** (`GitHubClient.fetchLatest()`). Every request uses an ephemeral, cache-free session with `User-Agent: Picnic-iOS-Updater`.

*Without a token (the default):*
1. `GET https://github.com/aryanwf/picnic-ios/releases/download/latest/version.json` with no credentials. github.com redirects to a signed `release-assets.githubusercontent.com` URL, and the redirect is followed.
2. The IPA URL is the manifest's `ipaURL`, falling back to `https://github.com/aryanwf/picnic-ios/releases/download/latest/Picnic.ipa`.

*With a token:*
1. `GET https://api.github.com/repos/aryanwf/picnic-ios/releases/tags/latest` with `Authorization: Bearer <token>`, `Accept: application/vnd.github+json` and `X-GitHub-Api-Version: 2022-11-28`.
2. It finds the `version.json` asset and downloads it through its API URL with `Accept: application/octet-stream`. GitHub redirects to signed storage, and the `Authorization` header is **removed on any redirect away from `api.github.com`**. The token is never sent to any other host.
3. The IPA URL is the release's `Picnic.ipa` asset API URL, falling back to the manifest's `ipaAssetAPIURL`.
4. If the API answers 401, 403 or 404 (a wrong, expired or rate-limited token), Picnic logs a warning and **falls back to the anonymous path above**.

*Then, either way:*
1. It decodes the manifest. `version`, `build`, `size` and `sha256` are required. `build` and `size` may also be strings. The schema is in the [README](../README.md#ci-and-releases).
2. It compares versions: the remote semantic version is compared with the running one first (`1.2` equals `1.2.0`, and a pre-release sorts before its release), then the build number. Newer means **update available**.

**What you see:**
- A floating **Update available** banner shows the version and the first item of the notes. Tap it to open the update sheet. Tap × or swipe it up to hide it for that build only. A later build shows it again.
- The update sheet shows the version, build, your current version, size, publish date, short commit and "What's new": the release notes grouped under their ✨ Features / 🐛 Fixes / ⚡ Performance / Other headings, each item rendered as inline markdown (bold scope, code, links). Notes without headings show as one list. The version itself is computed by CI from the conventional commits (see [Building](../README.md#building)). It also shows a notice up front if you're in a multitask window or not in LiveContainer, then the **Update now** and **Not now** buttons.
- The last manifest is cached in `UserDefaults`, so the banner survives a relaunch without a network.

## 4. The update pipeline

**Update now** starts `UpdateManager.runPipeline()`. The sheet lists the steps with progress rings and percentages, plus a live tail of the log. "Keep Picnic open until it's done."

You can tap **Cancel** until the *Locate installed app* step has finished. From *Swap in new version* on, cancelling isn't possible. While the pipeline runs, the sheet can't be swiped away.

| # | Step (as shown) | What happens | Main failures |
|---|---|---|---|
| 1 | **Check environment** | Reads the LiveContainer environment again and refuses early if an in-place update can't work (details below). Fetches the manifest again (anonymously, or through the API with a token) so it works on fresh data. The `sha256` must be 64 hex characters and `size` must be > 0. If the build isn't newer, it logs a warning and **reinstalls it anyway**. | Not running in LiveContainer, multitask mode, unexpected install location, any network or HTTP error, Release is still publishing, Unreadable version.json |
| 2 | **Download** | Downloads the IPA from its public link (or, with a token, the asset API URL) to `tmp/PicnicUpdate-<UUID>/Picnic.ipa`, following the redirect to storage. Shows "x MB of y MB". A token is only sent to `api.github.com` and is stripped on the redirect. 60 s request timeout, 30 min overall. | Network problem, 403 / 404 / other HTTP errors, Update cancelled |
| 3 | **Verify size and SHA-256** | Streams the file through SHA-256 in 1 MB chunks. The byte count must equal `size` and the digest must equal `sha256`. | Download size mismatch, Checksum mismatch |
| 4 | **Unpack** | Creates the staging folder `<Applications>/.<folder>.update`, then extracts the IPA there with Picnic's own ZIP reader. | Couldn't unpack the IPA, No write access |
| 5 | **Validate app** | Checks that the new bundle is really Picnic and matches the manifest. | Wrong app in the download, The download isn't a valid app, Unexpected version |
| 6 | **Locate installed app** | Checks the running bundle again right before touching it. | Unexpected install location, The download isn't a valid app (no `LCAppInfo.plist`), No write access |
| 7 | **Swap in new version** | Prepares the new bundle, then swaps the folders with two renames. Rolls back if the second rename fails. | Install failed, nothing changed / Install failed |
| 8 | **Restart LiveContainer** | Shown as the "Update installed" screen. See [§5](#5-relaunch-and-why-you-must-tap-picnic-in-livecontainer). | Couldn't restart LiveContainer |

### Step 1: what "in-place update possible" means

`LiveContainerEnvironment.requireSelfUpdatable()` requires all of the following:

- **`LC_HOME_PATH` is set.** LiveContainer sets it to its own real home folder before starting a guest app. If it's missing, the error is *Not running in LiveContainer*.
- **Not multitask.** Neither `LP_HOME_PATH` nor LiveContainer's `isLiveProcess` flag may be set. Otherwise the error is *Multitask mode can't self-update*.
- **`Bundle.main.bundleURL` ends in `.app`.** Inside LiveContainer this is the real on-disk folder, e.g. `…/Applications/com.aryanwf.picnic.app`. Its name is what LiveContainer calls `bundle-name`.
- **The bundle's parent folder is one of LiveContainer's two Applications folders:**
  - **Private**: `$LC_HOME_PATH/Documents/Applications` (the default).
  - **Shared**: `<app group>/LiveContainer/Applications`, used for "Convert to shared app" and when several LiveContainers share apps. The app group path comes from LiveContainer's `+[NSUserDefaults lcAppGroupPath]`.

  Paths are compared after standardizing and dropping a leading `/private`. Any other location gives *Unexpected install location*, and Picnic won't touch any files.

### Step 4: unpacking

The staging folder sits **next to the installed bundle**, in the same Applications folder. That keeps it on the same volume, so the swap is a real rename. Its name **doesn't end in `.app`**, so LiveContainer doesn't list it as an app.

The ZIP reader (`ZipExtractor.swift`) has no dependencies:

- It reads the central directory, including ZIP64.
- It handles stored and DEFLATE entries (through Apple's Compression framework) in chunks, so memory use stays flat.
- It checks every entry's size and **CRC-32**.
- It refuses unsafe archives: absolute paths, `..` or backslashes, absolute symlinks and encrypted entries are all rejected.
- The IPA must contain **exactly one** `Payload/*.app`.
- Unix modes are restored: 755 for executables, 644 for other files.

### Step 5: validation

- The new `Info.plist` must be readable, and its `CFBundleIdentifier` must be **`com.aryanwf.picnic`**. The manifest's `bundleID`, if present, must match too.
- **The running app must be Picnic.** If LiveContainer's *Use LiveContainer's bundle ID* option is on (`doUseLCBundleId` in `LCAppInfo.plist`), the running ID is LiveContainer's own, so Picnic checks `LCOrignalBundleIdentifier` (LiveContainer's spelling) instead.
- `CFBundleExecutable` must name a file that exists in the bundle. It is chmod-ed to 755.
- `CFBundleShortVersionString` and `CFBundleVersion` must equal the manifest's `version` and `build`. This catches a release that changed during the download.

### Step 6: locate

The environment is checked again. The installed bundle must exist and must contain **`LCAppInfo.plist`**, LiveContainer's per-app record. The Applications folder must be writable.

### Step 7: the LiveContainer swap

**Prepare the new bundle** (`BundleInstaller.prepare`):

1. Copy the installed bundle's **`LCAppInfo.plist`** into the new bundle **with every key kept**, except **`LCPatchRevision`, which is set to `-1`**. The file is written as a binary plist.
   - Keeping the file keeps the link to Picnic's data container (`LCDataUUID`, `LCContainers`), its tweak folder and all of LiveContainer's per-app settings.
   - `-1` is lower than any real patch revision, so LiveContainer will **re-patch and re-sign** the new executable the next time it launches Picnic from its list. Picnic deliberately doesn't hard-code LiveContainer's current revision number.
2. If `doUseLCBundleId` is on, copy the installed `Info.plist`'s `CFBundleIdentifier` (LiveContainer's ID) into the new `Info.plist`.
3. Remove `LCBundleIdentifier` and `LCBundleExecutable` from the new `Info.plist` if present. These are crash-recovery keys from an interrupted signing run.
4. Delete `LCAppIconLight.png` and `LCAppIconDark.png` from the new bundle, so LiveContainer regenerates the icon.

**Swap** (`BundleInstaller.swap`). Nothing is ever written into the running bundle. The running executable is memory-mapped, and overwriting it in place could get the process killed.

1. If an old backup `.<folder>.previous` exists, delete it.
2. **Rename 1**: current `…/<folder>.app` → `…/.<folder>.previous`.
3. **Rename 2**: staged `…/.<folder>.update/Payload/Picnic.app` → `…/<folder>.app`. The **folder name stays exactly the same**, because LiveContainer, its URLs, web clips and Shortcuts all refer to it.
4. If rename 2 fails, Picnic deletes anything half-moved at `<folder>.app` and **renames the backup back**. The error is *Install failed, nothing changed*, and you can retry. If even that rename fails, the error is *Install failed*. The log records where the previous app is (`.<folder>.previous`), and the staging folder is kept so nothing is lost.
5. Sanity check: read the version from the now-installed bundle and log it.

After a successful swap, Picnic does the following:

- It records a "pending toast" with the new version and build.
- It deletes the temp download folder and the now-empty staging folder.
- It moves to the **Update installed** screen. The sheet can't be swiped away from there.

The previous version stays at `.<folder>.previous` until the next launch.

Your **data is untouched**: LiveContainer keeps the data container, Keychain group and tweaks outside the `.app` folder, and the swap only replaces the `.app` folder.

## 5. Relaunch, and why you must tap Picnic in LiveContainer

The **Update installed** screen says: *"Tap Picnic in LiveContainer to finish. Picnic will close and LiveContainer will open its app list. When you tap Picnic there, LiveContainer prepares and signs version x.y.z (n) and opens it with all your data."*

**Restart LiveContainer** calls LiveContainer's own helper through the Objective-C runtime (Picnic doesn't link against LiveContainer):

```
+[LCSharedUtils launchToGuestAppWithURL:]  with  <scheme>://livecontainer-launch?bundle-name=ui
```

- `<scheme>` is the scheme of the LiveContainer that's running Picnic, read from `+[NSUserDefaults lcAppUrlScheme]`: `livecontainer`, `livecontainer2` or `livecontainer3`. It defaults to `livecontainer`.
- `bundle-name=ui` tells LiveContainer to start into its **app list** rather than straight into an app.
- LiveContainer then reopens itself and **kills Picnic's process**, so the call never returns. Picnic doesn't call `exit()` itself.

**Then tap Picnic in the list.** This is required, not just a convenience:

- LiveContainer patches and signs guest apps **only** when you launch them from its own UI (`runApp` → `signApp` → `patchExecAndSignIfNeed`). That code sees `LCPatchRevision = -1`, patches the new executable, sets the real revision, and force-signs it with your imported certificate (JIT-less mode). In JIT mode it only patches.
- Other launch paths start the binary directly and **skip patching and signing**. These include the Shortcuts "Launch App" fast path, switching to Picnic from another guest app, the share extension and relaunching straight into `bundle-name=<Picnic>`. The new, unsigned, unpatched binary then fails to load, and LiveContainer shows an error the next time its UI opens.
- That's why the screen warns: *"Don't open Picnic from a Shortcut or another app for this first launch, since those skip signing."* After that first launch from the list, any launch path works again.

**On the next start**, Picnic does three things:

1. It deletes the leftovers: `.<folder>.previous`, `.<folder>.update` and any `tmp/PicnicUpdate-*` folders.
2. If the running version and build match the pending toast, it logs "Update finished" and shows **"Updated to x.y.z (n)"** for 4 seconds. If they don't match, it logs a warning ("Expected … after the update, but running …").
3. It runs the usual throttled check.

If the helper is missing or refuses, you get *Couldn't restart LiveContainer*. The update is already installed. Use **Try restarting again**, or swipe LiveContainer away in the app switcher, open it again and tap Picnic.

## 6. Multitask mode is refused

LiveContainer can run a guest app in a floating **multitask window**, inside its `LiveProcess` extension. Picnic detects this from `LP_HOME_PATH` or LiveContainer's `isLiveProcess` flag, and it **refuses to self-update there, before downloading anything**:

- The extension has a different sandbox. Unless LiveContainer shares its private data with LiveProcess, Picnic can reach only its own `.app` folder, not the parent `Applications` folder. So it can't create the staging folder or rename the bundle.
- Even when the swap could work, the host LiveContainer UI keeps running with the **old `LCAppInfo` in memory**. It wouldn't re-patch, and a later save from it could overwrite the edited `LCAppInfo.plist`.

You see this in three places: the sheet's *Multitask window* notice ("Open Picnic full screen from LiveContainer to update in place"), the Settings status *Multitask window*, and, if you tap **Update now** anyway, the error *Multitask mode can't self-update*. To fix it, close the multitask window, launch Picnic full screen from LiveContainer's list and update again.

## 7. When something fails

Any error replaces the progress view with the failure screen (`UpdateFailureView`). It shows:

- **The error title** (for example *Checksum mismatch*) and **"Failed at: <step>"**.
- **A specific message** that says what happened, whether anything changed (almost always "Nothing was changed") and what to do. For a rejected token (401) or a rate limit (403 / 429) it also points to *Settings › Updates › GitHub token (optional)*.
- **Try again**, for retryable errors. These are network, HTTP, still-publishing, manifest, size, checksum, unzip, invalid bundle, version, permission, file and cancel errors, plus a swap failure that was rolled back. It isn't offered for: not in LiveContainer, multitask, unexpected location, bundle ID mismatch, a swap that couldn't be rolled back, or a failed relaunch.
- **Try restarting again**, only for *Couldn't restart LiveContainer*.
- **Copy details**, which copies a full diagnostics report to the clipboard (it says "Copied" for 2 s). Paste it into an issue. The report contains:
  - The app version, the running and expected bundle IDs, the bundle and executable paths, the repo and tag, whether a token is saved (masked, never the token), the auto-check setting and last check time, the check status, the install state and the failed step.
  - The iOS version and device model.
  - LiveContainer details:
    - status, `LC_HOME_PATH`, `LP_HOME_PATH`
    - whether the `LCSharedUtils` class is present
    - the `isLiveProcess` and `isSharedApp` flags
    - host scheme and app group path
    - Applications folder, its location and whether it's writable
    - the folder name
    - selected `LCAppInfo.plist` keys: `LCPatchRevision`, `doUseLCBundleId`, `LCOrignalBundleIdentifier`, `LCDataUUID`, `isJITNeeded`, `dontSign`, `MultitaskSpecified`
  - Every `LC_*` and `LP_*` environment variable, plus `HOME`, `CFFIXED_USER_HOME` and `TMPDIR`.
  - The raw `version.json` that was fetched.
  - The whole timestamped update log (up to 2,000 lines, in memory only).
- **Other ways to update**, the fallbacks:
  - **Copy IPA link** copies the manifest's `ipaURL` (`https://github.com/aryanwf/picnic-ios/releases/download/latest/Picnic.ipa`). The repo is public, so anyone can download it, no sign-in needed. Paste it into LiveContainer's install-from-URL field or Safari.
  - **Install via LiveContainer** opens `livecontainer://install?url=<ipaURL>`, and LiveContainer downloads and installs the public IPA itself. One caveat: LiveContainer **ignores this URL while a guest app (Picnic) is running inside it**, so it works best when Picnic isn't running in LiveContainer. Otherwise copy the link instead.
  - **Open release page in Safari** opens `https://github.com/aryanwf/picnic-ios/releases/tag/latest`. Download `Picnic.ipa`, then in LiveContainer tap **+** and install it, choosing to replace the existing app. In AltStore or SideStore, install it from **My Apps → +**.
  - **Open LiveContainer**: inside LiveContainer, this closes Picnic and opens the app list (the same helper as the relaunch). Elsewhere it opens `livecontainer://`.
- **View full update log**: the timestamped log, with errors in coral and warnings in pink. It has a menu with **Copy log**, **Copy log + diagnostics** and **Share diagnostics**. The same log is also linked from Settings.

Closing the sheet after a failure resets the state, so the next attempt starts clean.

## 8. Troubleshooting

| Symptom | Likely cause and fix |
|---|---|
| No banner ever | Check that **Check automatically** is on. Automatic checks run at most every 6 hours, so use **Check for updates** to force one. No token is needed. |
| *GitHub rejected the saved token* (401) | Only from **Test connection**: normal checks fall back to the public links. The token is wrong, expired or revoked. Remove it (it isn't needed) or use **Replace token**. |
| *Release not found* (404) | No `latest` release exists yet, or CI is replacing it right now. Try again in a minute, or push to `main` and let CI publish one. |
| *GitHub refused the request* (403 or 429) | Almost always a rate limit. The message includes GitHub's own text. Wait a few minutes. An optional token raises the API limit ([§1](#1-optional-create-a-github-token)). |
| *Release is still publishing* | CI is replacing the assets (old ones deleted, IPA uploaded before `version.json`). Try again in a minute. |
| *Unreadable version.json* | The manifest is missing a required key or has a bad `sha256` or `size`. Check the `Publish rolling "latest" release` step of the last `main` run. |
| *Download size mismatch* / *Checksum mismatch* | The download was cut short, or a new build was published mid-download. Nothing changed. **Try again**. |
| *Unexpected version* | The IPA's version or build differs from `version.json`, usually because the release changed while you downloaded. **Try again**. |
| *Wrong app in the download* | The IPA or the running app isn't `com.aryanwf.picnic` (for example a fork with another bundle ID, or LiveContainer's bundle-ID option without `LCOrignalBundleIdentifier`). Picnic won't overwrite itself with a different app. Install manually. |
| *Not running in LiveContainer* | You're on AltStore or SideStore, or LiveContainer didn't set `LC_HOME_PATH`. Use **Open release page in Safari** and reinstall through your store. |
| *Multitask mode can't self-update* | Close the floating window and open Picnic full screen from LiveContainer ([§6](#6-multitask-mode-is-refused)). |
| *Unexpected install location* | Picnic's bundle isn't in `Documents/Applications` or the shared `LiveContainer/Applications`. **Copy details** shows the paths. Reinstall it into LiveContainer normally. |
| *No write access* / the installed bundle has no `LCAppInfo.plist` | The Applications folder is read-only, or the app wasn't installed through LiveContainer's list. Reinstall the IPA in LiveContainer, launch it once from the list, then update again. |
| *Install failed, nothing changed* | The second rename failed and was rolled back. **Try again**. If it repeats, copy the details and check free space. |
| *Install failed* (not rolled back) | Rare. The previous app is in `.<folder>.previous` next to where Picnic was (the log has the exact path). Reinstall the IPA from the release in LiveContainer. Your data container is untouched. |
| *Couldn't restart LiveContainer* | The update is installed. Swipe LiveContainer away, reopen it and **tap Picnic in the list**. |
| LiveContainer shows an error, or Picnic crashes on the first launch after updating | It was probably launched through a Shortcut, another app or a direct `bundle-name=` link, which skips signing. Open LiveContainer and launch Picnic **from its list**. If it still fails, use LiveContainer's per-app *Force Re-sign*, or reinstall the IPA. |
| The update installed, but the old version still runs / no "Updated to" toast | LiveContainer launched before the swap, or launched a different copy (for example a second LiveContainer with its own copy of the app). The update log on launch shows "Expected … but running …". Force-quit LiveContainer, reopen it and tap Picnic. Check **Copy details** → *Applications folder*. |
| A strange `.com.aryanwf.picnic.app.previous` or `.update` folder | It's left over from an update and is deleted on the next Picnic launch. It isn't listed as an app because the name doesn't end in `.app`. |

## 9. Code map

| File | Role |
|---|---|
| `Core/Update/UpdateConfig.swift` | Repo owner and name, `latest` tag, asset names, bundle ID, 6 h interval, API host and version, Keychain and `UserDefaults` keys. Change `owner` and `repo` to point at a fork. |
| `Core/Update/UpdateManifest.swift` | `version.json` model, display helpers, version comparison entry point. |
| `Core/Update/AppVersion.swift` | `SemanticVersion`, the local version, `VersionComparison`. |
| `Core/Update/GitHubReleaseClient.swift` | Anonymous public-link fetch, optional token API fetch with public fallback, HTTP status → error mapping, `Authorization` stripping on redirect. |
| `Core/Update/AssetDownloader.swift` | Delegate-based IPA download with progress and cancellation. |
| `Core/Update/FileHasher.swift` | Streaming size + SHA-256, progress throttle. |
| `Core/Update/ZipExtractor.swift` | Minimal ZIP/ZIP64 reader and `Payload/*.app` extractor. |
| `Core/Update/LiveContainerEnvironment.swift` | Detection (`LC_HOME_PATH`, `LP_HOME_PATH`, `LCSharedUtils`), folder locations, `requireSelfUpdatable()`, `LCRuntime.launchToLiveContainerUI`. |
| `Core/Update/BundleInstaller.swift` | Validate, locate, prepare (`LCAppInfo.plist`), two-rename swap with rollback, cleanup. |
| `Core/Update/UpdateManager.swift` | State machine, checks, pipeline, relaunch, fallbacks, toast. |
| `Core/Update/UpdateError.swift` | Steps and every error with its title, message and retry rule. |
| `Core/Update/UpdateLog.swift`, `UpdateDiagnostics.swift` | In-memory log and the "Copy details" report. |
| `Core/Update/KeychainStore.swift` | Keychain wrapper and `GitHubTokenStore`. |
| `Features/Update/UpdateBanner.swift` | Banner, "Updated to" toast, `UpdateOverlay` (launch check + sheet host). |
| `Features/Update/UpdateSheet.swift` | Details, progress, and installed screens. |
| `Features/Update/UpdateFailureView.swift` | Failure screen, fallbacks, log view. |
| `Features/Settings/UpdateSettingsSection.swift` | Settings → Updates, optional GitHub token, LiveContainer status. |
