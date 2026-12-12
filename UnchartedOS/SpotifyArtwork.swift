import Foundation

/// Resolves the Spotify desktop track and downloads the largest available cover.
nonisolated enum SpotifyArtwork {
    struct Track: Sendable {
        let title: String
        let album: String?
    }

    private struct Embed: Decodable {
        let thumbnail_url: URL?
    }

    static func load(for expected: Track) async -> Data? {
        let script = """
        with timeout of 5 seconds
            if application id "com.spotify.client" is not running then return {}
            tell application id "com.spotify.client"
                set song to current track
                return {name of song, album of song, id of song, artwork url of song}
            end tell
        end timeout
        """
        guard let output = await Task.detached(operation: { run(script) }).value, !Task.isCancelled,
              output.count == 4, output[0].caseInsensitiveCompare(expected.title) == .orderedSame,
              expected.album.map({ $0.isEmpty || output[1].caseInsensitiveCompare($0) == .orderedSame }) ?? true else {
            return nil
        }

        if let url = URL(string: output[3]), let data = await fetchCover(from: url) {
            return data
        }

        let prefix = "spotify:track:"
        guard output[2].hasPrefix(prefix) else { return nil }
        let id = output[2].dropFirst(prefix.count)
        guard id.utf8.count == 22, id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }) else { return nil }

        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "open.spotify.com"
        endpoint.path = "/oembed"
        endpoint.queryItems = [URLQueryItem(name: "url", value: "https://open.spotify.com/track/\(id)")]
        guard let url = endpoint.url, let data = await download(url),
              let embed = try? JSONDecoder().decode(Embed.self, from: data),
              let coverURL = embed.thumbnail_url else { return nil }
        return await fetchCover(from: coverURL)
    }

    private static func fetchCover(from url: URL) async -> Data? {
        guard url.scheme == "https",
              let host = url.host, host == "i.scdn.co" || host.hasSuffix(".spotifycdn.com"),
              url.path.hasPrefix("/image/") else { return nil }

        let imageID = url.lastPathComponent
        // Spotify's standard album-cover variants share the same 24-character suffix.
        if imageID.hasPrefix("ab67616d0000"), imageID.count == 40 {
            let suffix = imageID.suffix(24)
            for sizeCode in ["82c1", "b273"] {
                let variant = url.deletingLastPathComponent().appendingPathComponent("ab67616d0000\(sizeCode)\(suffix)")
                if let data = await download(variant) { return data }
            }
        }

        return await download(url)
    }

    private static func download(_ url: URL) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let request = URLRequest(url: url, timeoutInterval: 8)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private static func run(_ script: String) -> [String]? {
        let output = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-s", "s", "-e", script]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, var value = String(data: bytes, encoding: .utf8) else { return nil }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // osascript's source-form list quotes and escapes each text value.
        guard value.first == "{", value.last == "}" else { return nil }
        let json = "[" + value.dropFirst().dropLast() + "]"
        return try? JSONDecoder().decode([String].self, from: Data(json.utf8))
    }
}
