# Maintaining Transmission for iOS

What the code and the README do not say. Open work is in the [issues](https://github.com/oliverames/transmission-ios/issues), and checks that need a real device are in [#5](https://github.com/oliverames/transmission-ios/issues/5).

## Rules

- This is a native Transmission client for iOS and has to keep feeling like one, not like a different app. New features use Transmission's words and fit into the screens it has.
- Keep the transfer card design in `App/Views/TransferRowView.swift`. Changes there fix problems and do not restyle it.
- This repository is public. Team IDs, signing profiles, API keys and private bundle identifiers stay out of it. `Config/Local.xcconfig` and `ExportOptions*.plist` are ignored for that reason.
- Transfer logic belongs in upstream `libtransmission`. `patches/libtransmission-ios.patch` records every change to it: seven files for iOS, and fixes for renaming, moving and the saved queue, with tests, that also belong upstream.

## Build and test

- Rebuild `Vendor/LibTransmission.xcframework` with `./scripts/build-libtransmission-ios.sh` after the submodule changes. Git ignores the result. The script does not apply `patches/`, which only records how the pinned commit differs from upstream.
- Run `xcodegen generate` after changing `project.yml` or adding a file, and commit the generated project.
- Tests run in GitHub Actions on a Mac runner, in about 20 minutes. A push cancels the run before it, so check that the commit you release has its own passing run.

## Release

1. Read the highest build number in App Store Connect and set `CURRENT_PROJECT_VERSION` above it.
2. Archive the tested commit with `Config/Local.xcconfig` in place. Pass `-allowProvisioningUpdates`, so Xcode registers the App Group and the extensions.
3. In the archive, check all four bundle identifiers, the App Group on the app, the widgets and the share extension, the icon and `PrivacyInfo.xcprivacy`.
4. Upload it for internal testing only.
5. Answer the encryption question: standard algorithms in addition to those in iOS, because the engine encrypts peer connections itself.

## State of 4.2.0 (10), December 28, 2026

**Checked on an open iPhone Duo, with build 3:** every settings switch, magnet and URL downloads, the transfer details, and pausing a stalled download in the background. A 1.33 GB download ran in the background from 17% to 99.9% with an earlier build.

**Builds 4 to 10 were checked only in the simulator.** What still needs a device, such as whether "Task failed" is gone, is in [#5](https://github.com/oliverames/transmission-ios/issues/5).

## Things that cost time

**Limits set by iOS**
- A share extension cannot open its app. What it receives waits in the App Group until someone opens Transmission. A Darwin notification tells an app that is already on screen.
- Local Peer Discovery needs Apple's multicast entitlement, so it is off and has no switch ([#2](https://github.com/oliverames/transmission-ios/issues/2)). Bonjour works without it.

- Safari opens another app only while it handles a tap, so the extension's `content.js` may not wait for anything first. The app fetches the torrent file itself and without Safari's cookies, so a file behind a sign-in has to be downloaded in Safari and opened from there.

**Background downloads**
- The simulator never starts background tasks. Test them on a device.
- iOS ends a continued task whose progress stands still and shows "Task failed", whatever the app reports. On an iPhone Duo with iOS 27 this took 33 to 34 seconds in eight of nine timed runs, and 67 in the other. The limit is not documented.
- If the app sets a title and calls `setTaskCompleted(success: true)` first, iOS shows the app's own words. `BackgroundDownload.swift` does this after 25 seconds without data. It also counts bytes and keeps finished downloads in the total, so progress never goes back.
- A "Task failed" tile stays, listed above newer ones, until the app is closed. Close the app between tests, or an old tile looks like a new failure.
- iOS closes an app that keeps `beginBackgroundTask` time too long, so hand it back early. RunningBoard then logs code `0x2182BAD2`, and there is no crash report. On an overloaded Mac the simulator gives a background app almost no processor time, so this can happen there even when the code is right ([#14](https://github.com/oliverames/transmission-ios/issues/14)).
- A closure from a main-actor class that iOS calls on another queue crashes the app on a device, even if it works in the simulator.

**iPhone Duo**
- A split view launched on a half-open phone folds with its old toolbar, without Back and Pause. The details need a new identity on each fold. Wrapping them in a `NavigationStack` was not reliable.
- iOS resizes the window for its app switcher pictures and hides the transfer list to fit. Ignoring that change is not enough: SwiftUI then believes the list is showing and cannot bring it back ([#13](https://github.com/oliverames/transmission-ios/issues/13)).
- Changing from a very large text size to a normal one can hide the title ([#9](https://github.com/oliverames/transmission-ios/issues/9)). Capping the title's text size and removing the toolbar title did not help.

**Engine**
- The engine can hold its lock for a while. The store's regular look at it, its settings and the details of a transfer are read off the main thread. Commands still read at once, so their effect shows, and a regular answer that is older than a command is dropped.
- Take the bridge's `_sessionMutex` before the engine's lock. Never wait for the engine while holding its lock.
- Save the engine's state after adding, starting, renaming, moving or removing, or a restart loses it. The engine itself saves every six minutes and at a clean stop, and iOS rarely gives it one. A new transfer without its resume file comes back in the default folder.
- The engine accepts peers on 127.0.0.1 only when they connect to it, never from a tracker, and turns them away until the transfer has started. `MetadataPeer` in the tests works that way.
- Only the VPN rule has a gate in the engine, and only for requests through Remote Access (`TRSetBlocksRPCStart`). For the other rules in `UsageRules.swift`, the store stops what runs at its next look. The engine also starts a transfer by itself after checking its files. Ask it which ones (`TRStartsWhenChecked`) instead of keeping track, because Remote Access can ask for that too.
- The `NSURLSession` backend has to apply speed limits and check for status 206 itself, as `libcurl` did.

**Files**
- Downloads stay in the app's own folder. A folder that iCloud Drive or another app manages is not reliable in the background, so finished files are copied to the chosen folder.
- Nothing may write over files that were there before a download, unless the person chose it after a full check. `Bridge/TRExistingFiles.h` holds the rules, and every way of adding goes through it. A magnet link is checked when the engine reports its details, before it opens any file.
- A transfer whose name is taken stays in its own new folder until its files are known to match. The engine renames files that do not match to ".part", so never point it at files that nobody has checked. `TRCheckExistingFiles` compares them without the transfer and only reads.
- Each magnet link without details has a mark in `MagnetsWithoutDetails`. If the app ends just as the details arrive, the next launch checks the name before anything starts.
- Remote Access bypasses these rules, but the engine refuses to rename or move onto other files. When a client only changes the location, the engine verifies what is in the new folder first. Parts that don't match are then downloaded over.
