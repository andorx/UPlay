# UPlay

A native macOS YouTube audio player. Save YouTube URLs to a personal library, organize them into groups, and play audio directly — no browser required.

![Default Screenshot](./UPlay/screenshots/Default.png)

## Features

- **Library management** — add YouTube video URLs and save them as named tracks
- **Groups** — organize tracks into folders; unassigned tracks live in a root "Unassigned Songs" list
- **Drag and drop** — drag songs between groups (and back to unassigned) directly in the sidebar
- **Play controls** — play/pause, previous track, next track, and a seek slider with elapsed/total time
- **Play All** — stream an entire group in order with lazy resolution (each track is fetched just before it plays)
- **Repeat modes** — Off, Repeat One, Repeat All in list
- **Volume control** — inline slider in the player bar
- **Menu bar extra** — shows now playing title, up-next title, play/pause toggle, repeat picker, and quick access to show or quit the app
- **Background playback** — closing the window hides the app to the menu bar; audio continues uninterrupted
- **Persistent library** — all groups and tracks are saved to `~/Library/Application Support/UPlay/groups.json`

## Requirements

- macOS 13 Ventura or later
- Swift 6 / Xcode 15+

## Building

### Xcode

Open `UPlay.xcworkspace` in Xcode and press **Run** (`⌘R`).

### Command line

```bash
./build_app.sh
open UPlay.app
```

The script compiles a release build and assembles a minimal `UPlay.app` bundle in the project root.

## Project Structure

```
UPlay/
├── Sources/UPlay/
│   ├── UPlayApp.swift          # App entry point, scene setup, window-hide interceptor
│   ├── Models/
│   │   └── URLGroup.swift      # URLItem and URLGroup value types
│   ├── Services/
│   │   ├── AudioPlayerService.swift   # AVQueuePlayer wrapper — playback, queue, history, repeat
│   │   ├── YouTubeService.swift       # YouTubeKit integration — stream URL + metadata resolution
│   │   └── URLGroupStore.swift        # In-memory store with JSON persistence
│   └── Views/
│       ├── MainView.swift             # Root layout: NavigationSplitView + PlayerView
│       ├── SidebarView.swift          # Group list with drag-drop targets
│       ├── SongListView.swift         # Track list, Add URL sheet, Play All
│       ├── PlayerView.swift           # Persistent bottom player bar
│       └── MenubarPlayerMenu.swift    # Menu bar extra UI
├── Package.swift
├── project.yml                 # XcodeGen project spec
└── build_app.sh                # CLI release build + app bundle script
```

## Architecture

The app uses three `ObservableObject` services injected as environment objects from `UPlayApp`:

| Service | Responsibility |
|---|---|
| `AudioPlayerService` | Wraps `AVQueuePlayer`. Manages the current track, resolved queue, deferred (lazy) queue, playback history stack, repeat modes, and navigation state (`canGoToPrevious/Next`). Handles YouTube CDN HTTP headers to avoid 403 errors. |
| `YouTubeService` | Uses [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit) to resolve a YouTube URL into a direct audio stream URL (`Track`). Prefers AAC/m4a streams over WebM for native `AVPlayer` compatibility. |
| `URLGroupStore` | Holds the in-memory library (`groups` + `unassignedItems`). Persists to JSON on every mutation via `didSet`. Supports item moves between groups and deduplication by normalized URL. |

Views are pure SwiftUI and read/write state exclusively through these services.

## Dependencies

- [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit) `~> 0.4.8` — YouTube stream extraction for Swift
