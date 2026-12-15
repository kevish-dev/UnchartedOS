# UnchartedOS

UnchartedOS is a macOS menu bar app for controlling music from the desktop or lock screen and listening in sync across Macs. Expand the player for animated album artwork and synced lyrics, or start a **Listen Together** session and share your Mac’s audio with up to eight guests.

## Download and install

[Download UnchartedOS from GitHub Releases](https://github.com/kevish-dev/UnchartedOS/releases/latest). The installer requires an **Apple silicon Mac with macOS 26.5 or later**.

1. Download the macOS ARM64 ZIP from the release’s **Assets** and unzip it.
2. Open the DMG and drag **UnchartedOS** to **Applications**. If Finder only mounts the disk image, select **UnchartedOS** under **Locations**.
3. Launch the app and play something in Spotify, Music, or a browser. Reveal the desktop to see the mini player, or press **Control–Command–Q** to use the lock-screen player. Open Settings or Listen Together from the UnchartedOS menu bar icon.

The release uses ad hoc signing and has no Apple notarization. macOS may ask you to approve the first launch in **System Settings → Privacy & Security**. [Apple’s first-launch guidance](https://support.apple.com/en-us/102445)

## Screenshots

### Mini player

![Compact player with album art and playback controls on the macOS Lock Screen](docs/screenshots/mini-player.png)

### Expanded artwork

![Expanded player with centered album art over a full-screen artwork backdrop](docs/screenshots/expanded-artwork.png)

### Expanded lyrics

![Expanded player with album art and controls on the left and synced lyrics on the right](docs/screenshots/expanded-lyrics.png)

## Desktop player

Drag the mini player by its title or artist area to move it around the desktop and between connected displays. UnchartedOS remembers where you leave it. Click the album cover to expand on that display, open synced lyrics with the lyrics button, and click the cover again to collapse.

Choose **Mini player placement** in **Settings → General** or from the window icon in the menu bar panel.

- **On Desktop** keeps the player behind app windows.
- **Regular Window** lets you click the player to bring it forward or select another app window to cover it. Use **Bring Mini Player Forward** from the menu bar panel if it is fully covered.
- **Always on Top** keeps the player above regular app windows.

## Lock-screen player

- **Compact controls.** See the current track and cover, play or pause, skip tracks, and scrub when the source reports a duration. The player stays visible through brief gaps in Now Playing during track changes.
- **Expanded artwork.** Click the cover to expand the player over an animated backdrop made from the current cover. Click it again to return to the mini player.
- **Synced lyrics.** Click the lyrics button in the expanded player to move the artwork to the left and show lyrics alongside it. UnchartedOS highlights words when exact timings are available and follows whole lines with line-level timestamps. Click a timed line to jump to that part of the track. The player remembers your last lyrics view. Timed lyrics depend on the track and version available in the lyrics catalog. [LRCLIB](https://lrclib.net/)
- **Multiple displays.** Show the lock-screen player on the main display, all connected displays, or any selection of built-in and external displays. The layout adjusts to each screen and selections are remembered when displays reconnect.

## Settings

Open Settings from the menu bar panel. The sidebar is searchable and uses native macOS Liquid Glass.

| Section | Controls |
| --- | --- |
| **General** | Show the desktop mini player, choose its placement, enable **Launch at login**, and check the installed version. |
| **Lock Screen** | Toggle the player, choose displays, and enable **Keep display awake** while the player is visible. |
| **Appearance** | Preview and choose from 20 player glass variants. |
| **Lyrics** | Preview **Stack**, **Focus**, **Glow**, and **Ripple**. Use **Lyrics timing** to bring late lyrics forward or early lyrics back. |
| **Artwork** | Enable the **Spotify cover artwork** upgrade. YouTube thumbnail upgrades run automatically for supported browser playback. |
| **Listen Together** | Find a nearby host, host a session, or adjust the guest’s speaker timing. |

### Artwork quality

- **Spotify** can load a verified **640 × 640** cover from the desktop app, Spotify’s Chrome web app, or Spotify in Brave. The web lookup reads the current song’s media metadata and requires the browser’s **Allow JavaScript from Apple Events** setting. [Chromium’s Automation documentation](https://www.chromium.org/developers/applescript/)
- **YouTube** matches the Now Playing title to a tab in Safari, Chrome, Edge, or Brave and reads the video ID from its URL. When a video matches, UnchartedOS tries the verified **1280 × 720** CDN thumbnail and falls back to a lower resolution when needed. Listen Together guests can fetch the same thumbnail by video ID.
- **Brave** artwork handling filters out browser or web-app icons, retries the lookup when the tab title lags behind playback, and preserves a verified cover for the current track.
- Allow **Automation** access if macOS prompts UnchartedOS to read the current Spotify track or identify a matching browser tab. Native Now Playing supplies the metadata and available artwork for other sources.

## Listen Together

One Mac hosts and up to **eight guest Macs** can join the same session. The menu bar panel and Settings both show nearby hosts, the pairing code, and connection status as you move through the session. Use the same UnchartedOS build on each Mac and start on a shared Wi-Fi or wired network.

1. On the host, open the UnchartedOS menu bar panel and click **Host**. Keep the six-digit code handy. It stays visible as guests join.
2. On each guest Mac, pause local audio and open **Listen Together**. Select the host under **Nearby Macs**, enter the host’s code, and click **Join**.
3. Play audio on the host from Spotify, Music, YouTube, or another app. Listen Together shares the host’s system audio. Allow **Local Network** access on participating Macs and **System Audio Recording** on the host when macOS prompts you.
4. Guests can join mid-song or leave independently. The host’s **Stop Hosting** button ends the session for everyone. When the source supports Now Playing, guests can see the host’s track and control playback from their desktop or lock screen.

### Sync and troubleshooting

- **Steady echo.** Open **Speaker delay** on the guest. Use a negative value if the guest sounds late, or a positive value if it sounds early. Adjust in 1 ms steps from −150 to +150 ms. Built-in speakers are a useful baseline.
- **Host missing.** Check **System Settings → Privacy & Security → Local Network** for UnchartedOS on the participating Macs, then refresh **Nearby Macs**. [Apple’s Local Network guide](https://support.apple.com/guide/mac-help/mchla4f49138/mac)
- **Host visible, pairing times out.** Check **System Settings → Network → Firewall → Options** on the host and make sure UnchartedOS can receive incoming connections. [Apple’s firewall guide](https://support.apple.com/guide/mac-help/mh11783/mac)
- **Audio output changed.** Start a fresh session after switching speakers or headphones so UnchartedOS can read the new device’s output latency. If a high-latency output cannot join a live session, connect it first when starting the next session.

The host captures stereo system audio with Core Audio and sends timestamped audio directly to the guest Macs over the local network. Bonjour handles discovery, the six-digit code authenticates pairing with SRP, and AES-GCM protects session messages. Each Mac compensates for its reported output latency using a shared playback schedule. The schedule intentionally adds at least 500 ms of capture-to-speaker delay for buffering. [Listening session implementation](UnchartedOS/ListeningSession/ListeningSession.swift) · [Audio capture and scheduling](UnchartedOS/ListeningSession/ListeningAudio.swift)

## Build from source

The project targets **macOS 26.5** and was built with **Xcode 27.2**.

```sh
git clone https://github.com/kevish-dev/UnchartedOS.git
cd UnchartedOS
open UnchartedOS.xcodeproj
```

Let Xcode resolve Swift packages. Select the **UnchartedOS** scheme and **My Mac**, then press **Command–R**. Choose your team under **Signing & Capabilities** if Xcode asks.

### Build a DMG

```sh
./scripts/build-dmg.sh
```

The [build script](scripts/build-dmg.sh) creates an ad hoc-signed Apple silicon Release build, verifies the DMG, and reveals it in Downloads. Run it from a signed-in macOS desktop session so Finder can save the installer layout. Allow Finder automation if macOS prompts you. Change the app target’s **Version** in Xcode to update the Settings version and installer filename.

### Run the tests

```sh
xcodebuild -project UnchartedOS.xcodeproj -scheme UnchartedOS \
  -destination 'platform=macOS,arch=arm64' -only-testing:UnchartedOSTests \
  CODE_SIGNING_ALLOWED=NO test
```

The unit suite covers playback state, artwork matching, lyric timing, display layouts, Bonjour discovery, authenticated pairing, audio buffering, and shared playback deadlines across guests. Physical speaker alignment and lock-screen behavior across multiple displays require live hardware testing.

## macOS integration and credits

- [MediaRemoteAdapter](https://github.com/ejbills/mediaremote-adapter) provides system Now Playing metadata and media controls through MediaRemote. [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) displays the player on the lock screen. Both rely on private macOS interfaces, so OS updates can affect those features.
- The custom lock-screen glass is adapted from [Atoll](https://github.com/Atoll-Labs/Atoll) and carries its [GPL-3.0-or-later notice](LICENSE-Atoll).
- [LRCLIB](https://lrclib.net/) supplies lyrics. [Yams](https://github.com/jpsim/Yams) parses word-timed lyrics files, and [swift-srp](https://github.com/adam-fowler/swift-srp) provides Listen Together pairing.
