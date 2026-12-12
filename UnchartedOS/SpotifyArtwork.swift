import Foundation
import ImageIO

/// Resolves the current Spotify track and downloads its 640 × 640 album cover.
nonisolated enum SpotifyArtwork {
    enum Source: Sendable {
        case desktop, chromeApp

        init?(bundleIdentifier: String?, applicationName: String?) {
            if bundleIdentifier == "com.spotify.client" {
                self = .desktop
            } else if bundleIdentifier?.hasPrefix("com.google.Chrome.app.") == true, applicationName == "Spotify" {
                self = .chromeApp
            } else {
                return nil
            }
        }
    }

    struct Track: Sendable {
        let title: String
        let artist: String?
        let album: String?
    }

    private struct BrowserMetadata: Decodable {
        let title: String
        let artist: String
        let album: String
        let artwork: [URL]
    }

    static func load(for expected: Track, source: Source) async -> Data? {
        let url = await Task.detached {
            switch source {
            case .desktop: desktopArtwork(for: expected)
            case .chromeApp: chromeArtwork(for: expected)
            }
        }.value
        guard let url, !Task.isCancelled else { return nil }
        return await fetchCover(from: url)
    }

    private static func desktopArtwork(for expected: Track) -> URL? {
        let script = """
        with timeout of 5 seconds
            if application id "com.spotify.client" is not running then return {}
            tell application id "com.spotify.client"
                set song to current track
                set separator to ASCII character 31
                return (name of song as text) & separator & (album of song as text) & separator & (artwork url of song as text)
            end tell
        end timeout
        """
        guard let output = run(script)?.components(separatedBy: "\u{1F}"),
              output.count == 3, output[0].caseInsensitiveCompare(expected.title) == .orderedSame,
              matches(expected.album, output[1]) else { return nil }
        return URL(string: output[2])
    }

    private static func chromeArtwork(for expected: Track) -> URL? {
        let script = """
        with timeout of 5 seconds
            if application id "com.google.Chrome" is not running then return ""
            set output to ""
            tell application id "com.google.Chrome"
                repeat with browserWindow in windows
                    repeat with browserTab in tabs of browserWindow
                        if URL of browserTab starts with "https://open.spotify.com/" then
                            set entry to execute browserTab javascript "JSON.stringify(navigator.mediaSession.metadata && {title:navigator.mediaSession.metadata.title,artist:navigator.mediaSession.metadata.artist,album:navigator.mediaSession.metadata.album,artwork:navigator.mediaSession.metadata.artwork.map(image=>image.src)})"
                            set output to output & entry & linefeed
                        end if
                    end repeat
                end repeat
            end tell
            return output
        end timeout
        """
        guard let output = run(script) else { return nil }
        return output.split(whereSeparator: \.isNewline).lazy.compactMap { line in
            guard let metadata = try? JSONDecoder().decode(BrowserMetadata.self, from: Data(line.utf8)),
                  metadata.title.caseInsensitiveCompare(expected.title) == .orderedSame,
                  matches(expected.artist, metadata.artist), matches(expected.album, metadata.album) else { return nil }
            return metadata.artwork.first { $0.lastPathComponent.hasPrefix("ab67616d0000") }
        }.first
    }

    private static func matches(_ expected: String?, _ actual: String) -> Bool {
        expected.map { $0.isEmpty || actual.caseInsensitiveCompare($0) == .orderedSame } ?? true
    }

    static func fetchCover(from url: URL) async -> Data? {
        guard url.scheme == "https",
              let host = url.host, host == "i.scdn.co" || host.hasSuffix(".spotifycdn.com"),
              url.path.hasPrefix("/image/") else { return nil }

        let imageID = url.lastPathComponent
        // Spotify's b273 album cover variant uses the same 24-character artwork suffix.
        guard imageID.hasPrefix("ab67616d0000"), imageID.utf8.count == 40,
              imageID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let coverURL = URL(string: "https://i.scdn.co/image/ab67616d0000b273\(imageID.suffix(24))"),
              let data = await download(coverURL),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == 640,
              properties[kCGImagePropertyPixelHeight] as? Int == 640 else { return nil }
        return data
    }

    private static func download(_ url: URL) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let request = URLRequest(url: url, timeoutInterval: 8)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private static func run(_ script: String) -> String? {
        let output = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let value = String(data: bytes, encoding: .utf8) else { return nil }
        return value.trimmingCharacters(in: .newlines)
    }
}
