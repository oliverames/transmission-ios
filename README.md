<p align="center">
  <img src="docs/icon.png" width="80" height="80" alt="Transmission for iOS">
</p>

<h1 align="center">Transmission for iOS</h1>

<p align="center">
  <strong>Native iOS 27 BitTorrent client built in Swift 6 and SwiftUI on top of upstream libtransmission</strong>
</p>

<p align="center">
  <code>iOS 27</code> &bull;
  <code>Swift 6 + SwiftUI</code> &bull;
  <code>Upstream libtransmission</code> &bull;
  <code>Liquid Glass</code> &bull;
  <code>iPhone Duo Ready</code>
</p>

<p align="center">
  <a href="https://github.com/oliverames/transmission-ios-engine-fork">
    <img src="https://img.shields.io/badge/engine-libtransmission_4.2-f5a542?style=flat-square" alt="libtransmission 4.2">
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/license-GPLv2_%2F_MIT-f5a542?style=flat-square" alt="License">
  </a>
  <a href="https://www.buymeacoffee.com/oliverames">
    <img src="https://img.shields.io/badge/Buy_Me_a_Coffee-support-f5a542?style=flat-square&logo=buy-me-a-coffee&logoColor=white" alt="Buy Me a Coffee">
  </a>
</p>

---

Transmission for iOS brings the real `libtransmission` engine to iPhone, iPhone Duo, and iPad in a native SwiftUI interface designed for iOS 27. It opens `magnet:` links and `.torrent` files directly on device, keeps transfers moving with iOS 27 background processing and Live Activities, and matches Transmission for Mac's full feature set down to the 18x18 Pieces Map and built-in RPC web interface.

## Why This Exists

Most BitTorrent apps on iOS are either remote controls for a desktop daemon or wrappers around old, forked C code that drifts away from upstream fixes. Transmission already has one of the cleanest, best-maintained C++ BitTorrent engines in existence, and its Mac app set the bar for what a quiet, native Apple client should feel like.

This project wraps upstream `libtransmission` with a thin Objective-C++ bridge and a native iOS 27 SwiftUI shell. All the heavy lifting stays in Transmission's own C++ core (DHT, PEX, uTP, encryption, blocklists, piece verification, torrent creation, and RPC), while Apple's platform frameworks handle the iOS layer: `NSURLSession` for tracker and web requests, CommonCrypto for SHA-1 and SHA-256, `BGContinuedProcessingTask` for background transfers, ActivityKit for Dynamic Island and Lock Screen Live Activities, and Liquid Glass chrome that adapts cleanly from a folded iPhone Duo cover screen to an unfolded split view.

## Screenshots

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/transfers-light.png" width="240" alt="Transfers Light"><br><sub>Transfers (Light)</sub></td>
    <td align="center"><img src="docs/screenshots/transfers-dark.png" width="240" alt="Transfers Dark"><br><sub>Transfers (Dark)</sub></td>
    <td align="center"><img src="docs/screenshots/inspector-activity.png" width="240" alt="Transfer Overview"><br><sub>Overview &amp; Pieces</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/inspector-files.png" width="240" alt="Files Tree"><br><sub>Hierarchical Files &amp; Quick Look</sub></td>
    <td align="center"><img src="docs/screenshots/inspector-peers.png" width="240" alt="Connected Peers"><br><sub>Peer Sources &amp; Connected Peers</sub></td>
    <td align="center"><img src="docs/screenshots/inspector-trackers.png" width="240" alt="Trackers"><br><sub>Multi-Tier Trackers</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/activity.png" width="240" alt="Activity & Throughput"><br><sub>Activity &amp; Live Throughput</sub></td>
    <td align="center"><img src="docs/screenshots/quick-limits.png" width="240" alt="Speed Limits Sheet"><br><sub>Speed Limits</sub></td>
    <td align="center"><img src="docs/screenshots/settings.png" width="240" alt="Settings"><br><sub>Settings &amp; Preferences</sub></td>
  </tr>
</table>

<details>
<summary>More screens (Transfer Options, Message Log, Groups, Add Torrent, Open Magnet Link, Create Torrent)</summary>

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/inspector-options.png" width="220" alt="Transfer Options"><br><sub>Per-Torrent Options</sub></td>
    <td align="center"><img src="docs/screenshots/message-log.png" width="220" alt="Message Log"><br><sub>Message Log</sub></td>
    <td align="center"><img src="docs/screenshots/transfer-groups.png" width="220" alt="Groups"><br><sub>Groups</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/add-options.png" width="220" alt="Add Torrent"><br><sub>Add Torrent</sub></td>
    <td align="center"><img src="docs/screenshots/add-magnet.png" width="220" alt="Open Magnet Link"><br><sub>Open Magnet Link</sub></td>
    <td align="center"><img src="docs/screenshots/create-torrent.png" width="220" alt="Create Torrent File"><br><sub>Create Torrent File</sub></td>
  </tr>
</table>

</details>

## Quick Start

### Prerequisites

- macOS with **Xcode 27** (iOS 27 SDK)
- Homebrew tools: `cmake`, `ninja`, and `xcodegen`

```bash
brew install cmake ninja xcodegen
```

### Build and Install

1. **Clone with submodules** so `Vendor/transmission` pulls upstream `libtransmission` and its third-party libraries:

```bash
git clone --recursive https://github.com/oliverames/transmission-ios.git
cd transmission-ios
```

2. **Build `LibTransmission.xcframework`** for both `iphoneos` (arm64) and `iphonesimulator` (arm64):

```bash
./scripts/build-libtransmission-ios.sh
```

3. **Generate the Xcode project** and open it:

```bash
xcodegen generate
open TransmissioniOS.xcodeproj
```

4. **Sign and run on your device**:
   - For a physical device, create `Config/Local.xcconfig` with your own values. Git ignores it, and the widget and background task identifiers follow the bundle identifier.

     ```text
     APP_BUNDLE_IDENTIFIER = com.example.transmission
     DEVELOPMENT_TEAM = YOURTEAMID
     CODE_SIGN_STYLE = Automatic
     ```

   - The widgets read transfer progress through the App Group `group.<your bundle identifier>`, which Xcode registers when it signs the app.

   - Connect your iPhone, iPhone Duo, or iPad (or pick an iOS 27 Simulator) and press **Run**.

### Command-Line Simulator Build and Tests

```bash
xcodebuild test \
  -project TransmissioniOS.xcodeproj \
  -scheme Transmission \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  CODE_SIGNING_ALLOWED=NO
```

## Feature Parity with Transmission for Mac

| Area | Capabilities |
|---|---|
| **Core Engine** | Upstream `libtransmission` 4.2 with DHT, PEX, uTP, UPnP / NAT-PMP port mapping, peer encryption, IP blocklist (`.gz` and `.txt`) with weekly updates, persistent `settings.json`, and `magnet:` / `.torrent` system handlers |
| **Transfers & Groups** | Liquid Glass filter pills (All, Active, Downloading, Seeding, Paused, Completed, Errors), 10 sort orders (including ETA and Tracker), collapsible group sections, drag-to-reorder queue, swipe actions, multi-select batch bar with Multi-Transfer Inspector, Detailed and Compact row modes, Pieces Bar and Availability bar modes, custom Transfer Groups with arbitrary colors, custom folders, and rich auto-assign rules (`Name`, `Comment`, `Any File`, `Tracker`, regex, `None`, and nested rule groups), labels, and a storage screen that finds files no transfer uses |
| **Inspector** | **Overview** (progress, where the files are, 18x18 Pieces Map with Progress/Availability modes, live throughput, integrity and date stats, metadata, magnet export), **Files** (hierarchical folder tree, selective download, priorities, a filter, Quick Look preview from the list or Files tab, films and songs that play while they download, here or in VLC and Infuse, and a rename that never takes another file's name), **Peers** (discovery breakdown, sortable peer list with flag legend, encryption/uTP flags, web seeds), **Trackers** (tiered list, add/edit/reannounce), **Options** (per-torrent bandwidth, ratio/idle limits, sequential download, peer limit, queue position, group) |
| **Add & Create** | Add Options sheet with file selection, manual-only gate, and group auto-assignment, auto-add Watch folder, configurable incomplete folder, a check before files that were already there are used, `magnet:` link handler and paste from clipboard, magnet links as QR codes, RSS feeds that tell you about new titles and add nothing by themselves, HTTP/HTTPS torrent URL fetcher, a share extension for links and `.torrent` files, a Safari extension that opens torrent links and lists those on a page, drag-and-drop, and full `.torrent` file creator with piece size selector, private flag, anonymize mode, and share sheet |
| **iOS Platform Integration** | iOS 27 `BGContinuedProcessingTask` with `NSProgress` plus `BGProcessingTask` / `BGAppRefreshTask`, ActivityKit Live Activities (Dynamic Island + Liquid Glass Lock Screen), Files app sharing (`Transmission / Downloads` and `Watch`), copies of finished downloads in a folder you choose, pausing or slowing down on cellular data, in Low Data Mode and in Low Power Mode, download and seeding completion notifications with selectable sounds, configurable removal prompts and suppressible alerts, active download app badge, a choice of app icons, and optional screen wake lock |
| **Siri, Shortcuts & Widgets** | App Intents to add, open, pause, resume, and check transfers, with ready-made App Shortcuts and transfers in Spotlight; Home Screen and Lock Screen widgets; Control Center controls for Speed Limit Mode and Pause; Pause and Speed Limit buttons on the Live Activity; Home Screen quick actions; and an iPad menu bar with keyboard shortcuts |
| **Adaptive Layout** | Sidebar-adaptable `TabView`, scroll-minimizing tab bar, floating Liquid Glass speed bar and Speed Limits sheet, single-column compact navigation, and side-by-side `NavigationSplitView` for unfolded iPhone Duo and iPad |
| **Remote & Diagnostics** | Control of Transmission servers on a computer or NAS, optional built-in Transmission Web Interface and RPC server (bundling upstream `web/public_html`), off by default and announced with Bonjour if you want, port-open checker, session and cumulative statistics, and searchable Message Log with severity filtering and export |

## How It Pulls Upstream Transmission

All BitTorrent protocol logic comes straight from Transmission via the `Vendor/transmission` git submodule (tracking [oliverames/transmission-ios-engine-fork](https://github.com/oliverames/transmission-ios-engine-fork), a fork of [transmission/transmission](https://github.com/transmission/transmission)).

To keep upstream merging clean, iOS portability is isolated to 7 files. [`patches/libtransmission-ios.patch`](patches/libtransmission-ios.patch) records them, plus fixes that keep a rename or a move from taking over other files and removed transfers out of the saved list:

- **`libtransmission/web-nsurlsession.mm`**: Replaces `libcurl` on iOS with a native `NSURLSession` implementation of `tr_web`, selected automatically by CMake via `-DWITH_WEB=nsurlsession`.
- **Apple CommonCrypto**: Uses Transmission's existing `-DWITH_CCRYPTO` backend instead of bundling OpenSSL.
- **CMake & POSIX guards**: Disables `MACOSX_BUNDLE` on iOS external projects (`cmake/TrMacros.cmake`), guards unsupported macOS-only calls (`subprocess-posix.cc`, `utils.cc`, `announcer-http.cc`), and supplies a small Darwin ABI header shim at `shims/include/net/route.h` so `libnatpmp` builds with zero submodule edits.

## Configuration and Build Options

| Option / Flag | Required | Default | Description |
|---|---|---|---|
| `IOS_DEPLOYMENT_TARGET` | No | `27.0` | Minimum iOS version passed to CMake when building `LibTransmission.xcframework` |
| `CMAKE_BUILD_TYPE` | No | `Release` | CMake build configuration (`Release` or `Debug`) for `libtransmission` |
| `TRANSMISSION_SRC` | No | `Vendor/transmission` | Path to a local Transmission checkout if building against a custom tree |
| `--ui-testing-demo` | No | (off) | Launch argument that loads isolated sample transfers for UI testing and screenshot review without touching live state |
| `--review-screen=<name>` | No | (off) | `DEBUG`-only launch argument that jumps directly to a screen (`transfers`, `inspector-activity`, `inspector-files`, `activity`, `log`, `settings`, `settings-<category>`, `quick-limits`, `add-options`, `create-torrent`, `groups`) |

## Project Structure

```text
transmission-ios/
├── App/
│   ├── Engine/TransmissionStore.swift          # @Observable state store & live polling
│   ├── Intents/                                # Siri, Shortcuts & Spotlight
│   ├── Models/TorrentModels.swift              # Value models, file tree builder, groups
│   ├── Services/
│   │   ├── BackgroundTransferCoordinator.swift # BGContinuedProcessingTask & BGTaskScheduler
│   │   └── LiveActivityCoordinator.swift       # ActivityKit lifecycle & throttling
│   ├── Theme/TransmissionTheme.swift           # Colors, UTType, byte/speed formatters
│   └── Views/                                  # SwiftUI screens (Transfers, Inspector, Activity, Log, Settings)
├── Config/                                     # Build identifiers, with an ignored Local.xcconfig override
├── Bridge/                                     # Thin Objective-C++ wrapper around libtransmission
├── Shared/                                     # Live Activity attributes, widget data & intents, and shared links
├── Widgets/                                    # Live Activity, Home & Lock Screen widgets, Control Center controls
├── Share/                                      # Share extension for links & .torrent files
├── Safari/                                     # Safari web extension for torrent links
├── Resources/                                  # App icons (Icon Composer) & PrivacyInfo.xcprivacy
├── Tests/ & UITests/                           # Unit tests (session persistence, creator, magnet) & UI tests
├── shims/include/net/route.h                   # Minimal BSD routing header for libnatpmp on iOS
├── patches/libtransmission-ios.patch           # Every change against upstream Transmission
├── scripts/build-libtransmission-ios.sh        # CMake + libtool + XCFramework builder
├── Vendor/transmission/                        # Git submodule pulling upstream libtransmission & web UI
└── project.yml                                 # XcodeGen project specification
```

## Export Compliance

The engine encrypts peer connections itself (Diffie-Hellman key exchange and RC4) in addition to the HTTPS that iOS provides. The project therefore leaves `ITSAppUsesNonExemptEncryption` unset, so anyone distributing a build answers App Store Connect's encryption questions for their own release.

## Maintaining

Build, test and release notes, and problems already solved, are in [`docs/MAINTAINING.md`](docs/MAINTAINING.md).

## License

Transmission for iOS follows upstream Transmission's licensing (GPLv2 / GPLv3 / MIT). See [`LICENSE`](LICENSE) for the full terms.

---

<p align="center">
  <a href="https://www.buymeacoffee.com/oliverames">
    <img src="https://img.shields.io/badge/Buy_Me_a_Coffee-support-f5a542?style=for-the-badge&logo=buy-me-a-coffee&logoColor=white" alt="Buy Me a Coffee">
  </a>
</p>

<p align="center">
  <sub>
    Built by <a href="https://ames.consulting">Oliver Ames</a> in Vermont
    &bull; <a href="https://github.com/oliverames">GitHub</a>
    &bull; <a href="https://linkedin.com/in/oliverames">LinkedIn</a>
    &bull; <a href="https://bsky.app/profile/oliverames.bsky.social">Bluesky</a>
  </sub>
</p>
