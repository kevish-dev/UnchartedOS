import Foundation

nonisolated enum ArtworkAppleScript {
    static func run(_ script: String) -> String? {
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
