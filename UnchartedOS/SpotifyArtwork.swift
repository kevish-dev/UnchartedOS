import Foundation
import ImageIO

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
                set separator to ASCII character 31
                return (name of song as text) & separator & (album of song as text) & separator & (id of song as text) & separator & (artwork url of song as text)
            end tell
        end timeout
        """
        guard let output = await Task.detached(operation: { run(script) }).value, !Task.isCancelled,
              output.count == 4, output[0].caseInsensitiveCompare(expected.title) == .orderedSame,
              expected.album.map({ $0.isEmpty || output[1].caseInsensitiveCompare($0) == .orderedSame }) ?? true else {
            return nil
        }

        var directCover: Data?
        if let url = URL(string: output[3]) {
            directCover = await fetchCover(from: url)
            if let directCover, pixelSize(of: directCover) >= 640 { return directCover }
        }

        return await largerCover(directCover, fetchEmbedCover(trackURI: output[2]))
    }

    private static func fetchEmbedCover(trackURI: String) async -> Data? {

        let prefix = "spotify:track:"
        guard trackURI.hasPrefix(prefix) else { return nil }
        let id = trackURI.dropFirst(prefix.count)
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

    static func fetchCover(from url: URL) async -> Data? {
        guard url.scheme == "https",
              let host = url.host, host == "i.scdn.co" || host.hasSuffix(".spotifycdn.com"),
              url.path.hasPrefix("/image/") else { return nil }

        let imageID = url.lastPathComponent
        var candidates = [url]
        // Spotify's standard album-cover sizes share the same image suffix.
        if imageID.hasPrefix("ab67616d0000"), imageID.count == 40, imageID.utf8.allSatisfy({
            (48...57).contains($0) || (97...102).contains($0)
        }) {
            let base = url.deletingLastPathComponent()
            let suffix = imageID.suffix(24)
            candidates = ["82c1", "b273"].map {
                base.appendingPathComponent("ab67616d0000\($0)\(suffix)")
            }.filter { $0 != url } + [url]
        }

        return await withTaskGroup(of: Data?.self) { group in
            for candidate in candidates {
                group.addTask { await download(candidate) }
            }
            var best: Data?
            for await data in group {
                best = largerCover(best, data)
            }
            return best
        }
    }

    private static func largerCover(_ first: Data?, _ second: Data?) -> Data? {
        let firstSize = first.map(pixelSize) ?? 0
        let secondSize = second.map(pixelSize) ?? 0
        if secondSize > firstSize { return second }
        return firstSize > 0 ? first : nil
    }

    private static func pixelSize(of data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return 0 }
        return min(width, height)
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
        process.arguments = ["-e", script]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let value = String(data: bytes, encoding: .utf8) else { return nil }
        return value.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1F}")
    }
}
