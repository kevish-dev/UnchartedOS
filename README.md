# UnchartedOS

UnchartedOS is a macOS menu bar app that puts your current music on the lock screen. Use the compact player to control playback, or click the cover to expand it into a full-screen artwork view with optional synced lyrics.

## Screenshots

### Mini player

![Compact player with album art and playback controls on the macOS Lock Screen](docs/screenshots/mini-player.png)

### Expanded artwork

![Expanded player with centered album art over a full-screen artwork backdrop](docs/screenshots/expanded-artwork.png)

### Expanded lyrics

![Expanded player with album art and controls on the left and synced lyrics on the right](docs/screenshots/expanded-lyrics.png)

## Features

- **Lock-screen playback** with album art, track details, previous and next track, play and pause, and scrubbing when track duration is available. The player stays visible through brief gaps in Now Playing data between tracks.
- **Expanded artwork** with a full-screen animated backdrop made from the current album cover. Click the cover again to return to the compact player.
- **Synced lyrics** in the expanded player. The lyrics button moves the player to the left and opens lyrics on the right. Timing follows individual words when the source provides word timestamps and follows whole lines otherwise. The app remembers whether lyrics were open. [Lyrics powered by LRCLIB](https://lrclib.net/)
- **Multiple displays** with independent layouts for the laptop and external monitors. Choose the main display, all connected displays, or specific displays. Selections are remembered when monitors reconnect.
- **Appearance and playback settings** with previews for 20 glass variants and four lyrics effects. You can also adjust lyrics timing, keep the display awake while the player is visible, and enable 640 × 640 Spotify covers.

## Build and run

The project targets **macOS 26.5 or later**. Use an Xcode version with a macOS SDK that supports this target. The project has been built and tested with Xcode 27.2.

```sh
git clone https://github.com/kevish-dev/UnchartedOS.git
cd UnchartedOS
open UnchartedOS.xcodeproj
```

1. Let Xcode resolve the Swift package dependencies.
2. If Xcode prompts for signing, select your own team under **Signing & Capabilities**.
3. Select the **UnchartedOS** scheme and **My Mac**, then press **⌘R**.
4. Start music in an app that publishes macOS Now Playing information, such as Apple Music or Spotify, then lock the screen with **Control–Command–Q**.

Open **Settings** from the UnchartedOS menu bar icon. Turn on **Launch at login** to start UnchartedOS automatically when you sign in. To choose a single external monitor or a combination of displays, select **Show player on → Selected displays → Choose displays…** and check the screens you want.

If lyrics feel late, set **Lyrics timing** to an earlier value. Spotify cover artwork uses macOS Automation to identify the current track in the Spotify desktop app or Spotify’s Chrome app. For the Chrome app, enable **View → Developer → Allow JavaScript from Apple Events** in Chrome. UnchartedOS requests the 640 × 640 Spotify cover.

## Tests

Run **Product → Test** in Xcode, or run the unit tests from the repository root.

```sh
xcodebuild -project UnchartedOS.xcodeproj -scheme UnchartedOS \
  -destination 'platform=macOS' -only-testing:UnchartedOSTests \
  CODE_SIGNING_ALLOWED=NO test
```

The unit tests cover playback state, lyrics parsing, and player bounds for laptop, 1440p, ultrawide, and portrait display layouts. Hardware coverage for the lock-screen overlay requires a live multi-display session.

## Credits

- The custom glass implementation is adapted from Atoll and carries its GPL-3.0-or-later notice. [Atoll source](https://github.com/Atoll-Labs/Atoll) · [Atoll license notice](LICENSE-Atoll)
- Now Playing and lock-screen window support use [MediaRemoteAdapter](https://github.com/ejbills/mediaremote-adapter) and [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow).
