# Jsland

**A Dynamic Island–style workspace for your Mac.** Move your pointer toward the notch to reveal a compact panel for clipboard history, files, quick notes, timers, Docker containers, and local dev servers.

## Features

| Feature | What it does |
| --- | --- |
| **Clipboard History** | Keeps up to 20 recent, distinct text copies after you opt in. Click a card or its copy icon to put the full text back on the clipboard. |
| **Shelf** | Holds references to local files. Drop a file from Finder onto the island, switch apps or Spaces, then drag the file from Shelf into the destination. |
| **Quick Notes** | Write a note or checklist without leaving your current app. Changes save automatically, and pinned notes stay at the top. |
| **Timer & Pomodoro** | Run a countdown, stopwatch, or repeating focus and break timer, with progress next to the notch even when the island is closed. |
| **Docker Monitor** | Check running and stopped containers, their CPU and memory use, start/stop/restart them, and read recent logs without opening a terminal. Automatically refreshed while the tab is open. |
| **Local Server** | Automatically finds HTTP servers listening on localhost and opens them in your browser with one click. |

## Getting started

### Download

Prebuilt **Apple Silicon** app bundles are attached to [GitHub Releases](../../releases). Download `jsland-<version>-macOS.dmg` or `.zip`, then move `jsland.app` to Applications.

The release builds are ad-hoc signed and not notarized yet. On first launch, right-click `jsland.app` and choose **Open**, or allow it from **System Settings → Privacy & Security**.

### Run from source

Requires **macOS** and **Swift 6.4 or later**, available through Xcode or the Xcode Command Line Tools.

From the repository root:

```sh
swift run jsland
```

jsland runs as a regular app with a Dock icon. Hover near the notch to open the island. On a Mac without a notch, hover near the top center of the display. The tab bar uses icons; hover over one to see its name. To launch jsland at login, right-click its Dock icon and choose **Options → Open at Login**. To quit, use the Dock icon menu, right-click the island and choose **Quit jsland**, or press `Ctrl+C` in the terminal.

## Using the island

### Clipboard History

1. Open the Clipboard tab and click **Enable History**.
2. Copy text normally with `⌘C`. New copies appear at the top of the list.
3. Click an older entry, then press `⌘V` in your destination app.

Clipboard History stores text in memory for the current session. **Clear History** removes the saved entries without clearing the macOS clipboard.

### Shelf

1. Drag a local file from Finder toward the island. Shelf opens automatically when the file enters the drop area.
2. Drop the file, switch to the destination app or Space, then reopen the island.
3. Drag the file from Shelf into an app that accepts file drops.

Shelf does not copy or move the original when you add an item. The original must stay at the same path to be dragged again. Click **×** to remove an item from Shelf without deleting the original. Like Clipboard History, Shelf resets when jsland quits.

### Quick Notes

Open the Quick Notes tab and choose the **New text note** or **New checklist** icon. Add a title and start writing, or add and check off checklist items. Pin an important note to keep it at the top. Click **Done** or press `Esc` to return to the list.

Notes, checkmarks, and pins are saved to `Documents/jsland/notes.json` and survive a restart. If your Documents folder is synced by iCloud Drive, the file may sync with it; jsland does not run its own sync service.

### Timer & Pomodoro

Open the **Timer** tab and choose **Countdown**, **Stopwatch**, or **Pomodoro**. Set a countdown duration or adjust the default 25-minute focus and 5-minute break. Use the play, pause, and reset controls to manage the session.

Switching tabs or closing the island does not stop the timer. Starting another mode pauses the previous one. Countdown and Pomodoro show remaining progress beside the notch; a dot indicates a running stopwatch. Timers catch up after sleep but do not persist after jsland quits. System notifications require a bundled app and macOS permission; `swift run` still shows completion beside the notch.

### Docker Monitor

Open the **Docker** tab to see the current Docker context's containers. Running containers show CPU and memory use; click a container for its image, published ports, state, memory usage and limit, and recent logs. From the detail view you can start, stop, or restart the container; stopping and restarting ask for inline confirmation first. Logs are fetched on demand and show the last 200 lines.

The list refreshes every few seconds while the tab is open and stops polling when you leave the tab or close the island. Polling pauses during an action, then refreshes immediately when it finishes. If the Docker CLI is missing or Docker Engine is unreachable, the tab explains which one is unavailable. jsland does not delete containers, volumes, or images, and no Docker credentials or container data are stored by jsland.

### Local Server

Open the **Local Server** tab to see HTTP dev servers currently listening on `localhost`. Detection uses `lsof`, filters out macOS background services and bundled app-internal listeners, and checks that each port responds over HTTP. Click a row to open `http://localhost:<port>` in your default browser.

The list refreshes every two seconds while you are on the tab and stops when you leave the tab or close the island. Nothing is registered or saved, and jsland does not start or stop your servers. HTTPS-only servers are not detected in this version.

## Development

jsland is a native macOS app built with Swift, AppKit, and Swift Package Manager.

```sh
swift test
```

The app icon source is `Sources/jsland/Resources/AppIcon.svg`. Regenerate the `.icns` after changing it with:

```sh
./scripts/generate-icon.sh
```

To build a local `.app`, zip, and DMG:

```sh
./scripts/package-app.sh 0.1.0
```

Outputs are written to `dist/`. CI runs `swift test` on pushes and pull requests. Pushing a version tag such as `v0.1.0`, or running the **Release** workflow manually from GitHub Actions, tests, packages, and publishes the zip, DMG, and checksums to GitHub Releases.

If Command Line Tools 27.0 reports missing `Developer/usr/lib` or `Developer/Library/Frameworks` search paths, this is a [known Swift Build issue](https://github.com/swiftlang/swift-package-manager/issues/10557), not an extra dependency required by jsland.
