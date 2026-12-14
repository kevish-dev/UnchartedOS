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

## Listen Together

Run the same build on all participating Macs over the same Wi-Fi or wired network. One host can share audio with up to eight guest Macs. Start with built-in speakers when checking synchronization.

1. On Mac A, click the UnchartedOS menu bar icon and choose **Host**. A six-digit code appears and stays on the host panel as guests join.
2. Pause local audio on each guest Mac. Open the same menu bar panel, select Mac A under **Nearby Macs**, enter the host’s code, and click **Join**. Allow local network access when prompted. Allow system audio recording on Mac A when you start sharing.
3. On Mac A, play audio from Spotify Desktop, Spotify in a browser, YouTube, or another app. Listen Together shares the Mac’s system audio, including sounds from other apps.
4. Listen for echo. The app compensates for each output’s reported latency. On any guest Mac that sounds early or late, open **Speaker delay** and start at 0 ms, then adjust it in 1 ms steps if the speakers still sound slightly apart.
5. Switch apps, pause, and seek. For apps that publish macOS Now Playing, guest lock screens can show the host’s track and use the host app’s available playback controls.
6. Guests can leave independently. **Stop Hosting** ends the session for everyone. If you switch audio devices during a session, start a new session to use those devices’ timing.

If the host does not appear, allow UnchartedOS under **System Settings → Privacy & Security → Local Network** on both Macs, then use the refresh button next to **Nearby Macs**. If the host appears and pairing times out, check **System Settings → Network → Firewall → Options** on the host Mac and allow incoming connections for UnchartedOS.

## Build a DMG

From the repository root, run the [DMG build script](scripts/build-dmg.sh).

```sh
./scripts/build-dmg.sh
```

The script builds the current checkout in Release mode, verifies the disk image, and reveals it in Downloads. The DMG is an Apple silicon build signed for local testing. Update the app target’s **Version** in Xcode to change the version in the filename.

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
