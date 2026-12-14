import Foundation
import ImageIO

nonisolated enum YouTubeArtwork {
    enum Browser: String, CaseIterable, Sendable {
        case chrome = "com.google.Chrome"
        case safari = "com.apple.Safari"
        case edge = "com.microsoft.edgemac"
        case brave = "com.brave.Browser"
        case braveBeta = "com.brave.Browser.beta"
        case braveNightly = "com.brave.Browser.nightly"
        case braveOrigin = "com.brave.Browser.origin"

        init?(bundleIdentifier: String?, applicationName: String?) {
            if let bundleIdentifier,
               let browser = Self.allCases.first(where: {
                   bundleIdentifier.caseInsensitiveCompare($0.rawValue) == .orderedSame
               }) {
                self = browser
            } else if let bundleIdentifier,
                      let browser = Self.allCases.first(where: {
                          bundleIdentifier.lowercased().hasPrefix($0.rawValue.lowercased() + ".app.")
                      }), browser.isBrave || (browser == .chrome && applicationName == "YouTube") {
                self = browser
            } else if bundleIdentifier == nil, applicationName == "Brave Browser" || applicationName == "Brave" {
                self = .brave
            } else {
                return nil
            }
        }

        var isBrave: Bool {
            switch self {
            case .brave, .braveBeta, .braveNightly, .braveOrigin: true
            default: false
            }
        }

        var titleProperty: String { self == .safari ? "name" : "title" }
    }

    static func resolveVideo(title: String, browser: Browser) async -> String? {
        let script = """
        with timeout of 5 seconds
            if application id "\(browser.rawValue)" is not running then return ""
            set output to ""
            set fieldDivider to ASCII character 31
            set rowDivider to ASCII character 30
            tell application id "\(browser.rawValue)"
                repeat with browserWindow in windows
                    repeat with browserTab in tabs of browserWindow
                        try
                            set tabURL to URL of browserTab as text
                            if tabURL starts with "https://www.youtube.com/" or tabURL starts with "https://youtube.com/" or tabURL starts with "https://m.youtube.com/" or tabURL starts with "https://youtu.be/" then
                                set output to output & tabURL & fieldDivider & (\(browser.titleProperty) of browserTab as text) & rowDivider
                            end if
                        end try
                    end repeat
                end repeat
            end tell
            return output
        end timeout
        """
        let output = await Task.detached { ArtworkAppleScript.run(script) }.value
        guard let output, !Task.isCancelled else { return nil }
        let tabs = output.split(separator: "\u{1E}").compactMap { row -> (URL, String)? in
            let fields = row.split(separator: "\u{1F}", maxSplits: 1)
            guard fields.count == 2, let url = URL(string: String(fields[0])) else { return nil }
            return (url, String(fields[1]))
        }
        return matchingVideo(title: title, tabs: tabs)
    }

    static func matchingVideo(title: String, tabs: [(URL, String)]) -> String? {
        let expected = normalizedTitle(title)
        guard !expected.isEmpty else { return nil }
        let matchingIDs = Set(tabs.compactMap { url, tabTitle in
            normalizedTitle(tabTitle) == expected ? videoID(from: url) : nil
        })
        return matchingIDs.count == 1 ? matchingIDs.first : nil
    }

    private static func normalizedTitle(_ title: String) -> String {
        var text = title.precomposedStringWithCanonicalMapping
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        // Browser window titles can append both the site and browser name.
        for suffix in [" - brave browser", " — brave browser", " - brave", " — brave",
                       " - youtube", " — youtube", " – youtube"] where text.hasSuffix(suffix) {
            text.removeLast(suffix.count)
        }
        return text
    }

    static func videoID(from url: URL) -> String? {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return nil }
        let path = url.path.split(separator: "/")
        let id: String?
        switch host {
        case "youtu.be":
            id = path.count == 1 ? String(path[0]) : nil
        case "www.youtube.com", "youtube.com", "m.youtube.com":
            if path == ["watch"] {
                id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
            } else if path.count == 2, ["shorts", "live", "embed"].contains(path[0]) {
                id = String(path[1])
            } else {
                id = nil
            }
        default:
            id = nil
        }
        return id.flatMap { isVideoID($0) ? $0 : nil }
    }

    static func isVideoID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 45 || byte == 95
        }
    }

    static func fetchThumbnail(videoID: String) async -> Data? {
        guard isVideoID(videoID) else { return nil }
        let variants = [("maxresdefault", 720), ("hq720", 720), ("sddefault", 480), ("hqdefault", 360)]
        for (variant, minimumShortEdge) in variants {
            guard !Task.isCancelled else { return nil }
            let url = URL(string: "https://i.ytimg.com/vi/\(videoID)/\(variant).jpg")!
            let request = URLRequest(url: url, timeoutInterval: 5)
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let response = response as? HTTPURLResponse, response.statusCode == 200,
                  response.url?.host == "i.ytimg.com",
                  let pixels = thumbnailShortEdge(data), pixels >= minimumShortEdge else { continue }
            return data
        }
        return nil
    }

    private static func thumbnailShortEdge(_ data: Data) -> Int? {
        guard data.count <= 4_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) <= 4096 else { return nil }
        return min(width, height)
    }
}
