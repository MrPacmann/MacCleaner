<div align="center">
  <img src="Design/icon.png" width="160" alt="Mac Cleaner icon">
  <h1>Mac Cleaner</h1>
  <p>A native macOS disk cleaner built with SwiftUI.<br>No telemetry, no subscriptions, no "Mac boosting" — just facts and control.</p>

  <p>
    <a href="https://github.com/MrPacmann/MacCleaner/releases/latest"><img src="https://img.shields.io/github/v/release/MrPacmann/MacCleaner?label=release" alt="Release"></a>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B-blue" alt="Platform">
    <img src="https://img.shields.io/badge/swift-native-orange" alt="Swift">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="License"></a>
  </p>

  <p><b>English</b> · <a href="README.ru.md">Русский</a> · <a href="ROADMAP.md">Roadmap</a></p>
</div>

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/01-overview.png" width="49%" alt="Disk overview — dark">
  <img src="docs/screenshots/14-overview-light.png" width="49%" alt="Disk overview — light">
</p>
<p align="center">
  <img src="docs/screenshots/04-map.png" width="49%" alt="Disk map (treemap)">
  <img src="docs/screenshots/08-junk.png" width="49%" alt="System junk">
</p>

## Features

- **Disk Overview** — space usage by category, drill down into the files of each category
- **Statistics & Smart Suggestions** — total space freed with a weekly chart, plus hints on what to clean first
- **Incremental Scanning** — rescans only changed folders, dramatically faster
- **Disk Map** — interactive folder treemap, DaisyDisk-style
- **Large Files & Heavy Folders** — 50 MB+ files and 100 MB+ folders, with search and sorting
- **Duplicates** — exact content comparison (SHA-256)
- **Applications** — uninstall with leftovers, reset app data without removing the app, long-unused apps, "orphan" leftovers of removed apps (Application Support, Containers, LaunchAgents and more)
- **System Junk** — caches and logs, Xcode (DerivedData, simulators, DeviceSupport), package managers (npm, pip, Homebrew, Gradle, Maven, SwiftPM, Cargo, Go), node_modules, project build dirs (dist, .next, target, build, Pods, venv), Docker, iPhone/iPad backups, Mail attachments & caches, Steam games (sizes, workshop content, shader caches), crash logs, partial downloads, broken plists, browser history and cookies
- **Monitor** — CPU, memory, disk, battery, thermal state and network in real time; public IP with country flag (spot an active VPN); battery health (cycles, wear %, condition) and charge of Bluetooth devices (AirPods L/R, mouse, keyboard)
- **Permission Audit** — which apps can access the camera, microphone, full disk, screen recording and more, with one-click links to System Settings
- **Sentinel** — watches the Trash: drop an .app there and it offers to clean its leftovers right away
- **System Extensions** — Quick Look, internet plug-ins, services, preference panes, Spotlight importers
- **Login Items** — user agents, including broken ones (the app is already gone)
- **Downloads** — files older than 30 days
- **Trash** — browse and empty
- **History** — cleanup log, free-space chart and "what grew since last scan"
- **Menu Bar** — live metrics panel where every section is clickable and opens the matching tab, plus a choice of 12 animated icons (trash can, engine rotor, sheep, bee and more); animation speed follows CPU load and goes easy on the battery
- **Notifications** — new-version alerts (checked hourly) and a smart "N GB of junk piled up" reminder; both optional
- **Shortcuts** — "Start scan" and "Empty Trash" actions for Apple Shortcuts and Siri
- **Auto-updates** — the app downloads new versions from GitHub Releases and installs them itself
- **Launch at login** — optional autostart
- **Hotkeys** — ⌘1…⌘0 to jump between sections, ⌘F to search, ⌘⌫ to delete selected
- **Built-in Help** — shortcuts, how the app works and full version history, right in Settings
- Russian and English UI; dark, light and auto (follows system) themes

## Safety

- Deletion goes **to the Trash only** — everything is one click away from being restored
- No system files, no SIP-protected paths
- All scanning is local; network is used only to check for updates

## Download

Grab the DMG from the [latest release](https://github.com/MrPacmann/MacCleaner/releases/latest), open it and drag MacCleaner to Applications.

### If macOS says it "cannot verify that the file is free of malware"

That's Gatekeeper's standard reaction to a free ad-hoc signature — the app is not notarized by Apple. To get past it:

1. Click **"Done"** in the dialog (not "Move to Trash")
2. Open **System Settings → Privacy & Security**
3. Scroll down — you'll see a note about MacCleaner with an **"Open Anyway"** button
4. Confirm — the app launches, and macOS won't ask again

Or run one command in Terminal after installing to Applications:

```bash
xattr -dr com.apple.quarantine /Applications/MacCleaner.app
```

This is needed **once, at first install**. In-app updates (Settings → Updates) are downloaded by MacCleaner itself and install without this dialog.

After launch, grant **Full Disk Access** (Settings → Permissions inside the app) — otherwise some folders will be invisible to scans.

## Build from Source

Only Xcode Command Line Tools are needed — one script does everything:

```bash
git clone https://github.com/MrPacmann/MacCleaner.git
cd MacCleaner
./build.sh
open build/MacCleaner.app
```

## Tech

SwiftUI · Observation · CryptoKit · Charts · AppIntents · zero external dependencies · macOS 14+

## Author

Stepan Trushin — [github.com/MrPacmann](https://github.com/MrPacmann)
