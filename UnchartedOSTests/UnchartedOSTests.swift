//
//  UnchartedOSTests.swift
//  UnchartedOSTests
//
//  Created by Kevish Sewliya on 04/08/26.
//

import Combine
import MediaRemoteAdapter

import XCTest
@testable import UnchartedOS

final class UnchartedOSTests: XCTestCase {

    func testYouTubeArtworkIdentifiesTheExactVideo() throws {
        let watch = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=4ZZ5oRgF5qw&t=60"))
        let short = try XCTUnwrap(URL(string: "https://www.youtube.com/shorts/4ZZ5oRgF5qw"))
        let share = try XCTUnwrap(URL(string: "https://youtu.be/4ZZ5oRgF5qw?si=abc"))
        let unrelated = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw"))
        let unknownSite = try XCTUnwrap(URL(string: "https://youtube.com.example.org/watch?v=4ZZ5oRgF5qw"))

        for url in [watch, short, share] { XCTAssertEqual(YouTubeArtwork.videoID(from: url), "4ZZ5oRgF5qw") }
        XCTAssertNil(YouTubeArtwork.videoID(from: unknownSite))
        XCTAssertFalse(YouTubeArtwork.isVideoID("../../cover"))
        XCTAssertEqual(YouTubeArtwork.matchingVideo(title: "Current video", tabs: [
            (unrelated, "Other video - YouTube"), (watch, "Current video - YouTube"), (share, "Current video")
        ]), "4ZZ5oRgF5qw")
        XCTAssertNil(YouTubeArtwork.matchingVideo(title: "Current video", tabs: [
            (unrelated, "Current video - YouTube"), (watch, "Current video - YouTube")
        ]))
    }

    func testBraveWebAppAndBrowserTitlesResolveYouTubeArtwork() throws {
        let stable = YouTubeArtwork.Browser(bundleIdentifier: "com.brave.Browser.app.video", applicationName: "YouTube")
        let beta = YouTubeArtwork.Browser(bundleIdentifier: "com.brave.Browser.beta.app.video", applicationName: nil)
        XCTAssertEqual(stable, .brave)
        XCTAssertEqual(beta, .braveBeta)
        XCTAssertEqual(YouTubeArtwork.Browser(bundleIdentifier: nil, applicationName: "Brave Browser"), .brave)
        XCTAssertNil(YouTubeArtwork.Browser(bundleIdentifier: "com.brave.Browser.helper", applicationName: "Brave Browser"))

        let watch = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=4ZZ5oRgF5qw"))
        let other = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw"))
        XCTAssertEqual(YouTubeArtwork.matchingVideo(title: "Current video", tabs: [
            (other, "Similar Current video — YouTube - Brave Browser"),
            (watch, "Current video — YouTube - Brave Browser")
        ]), "4ZZ5oRgF5qw")
    }

    @MainActor
    func testPlayerFitsLaptopAndExternalDisplays() {
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let ultrawide = CGRect(x: -3440, y: -140, width: 3440, height: 1440)
        let displays = [
            laptop,
            ultrawide,
            CGRect(x: -1720, y: 250, width: 1720, height: 720),
            CGRect(x: 1512, y: 200, width: 2560, height: 1440),
            CGRect(x: 1512, y: -720, width: 1080, height: 1920),
            CGRect(x: 0, y: 982, width: 1024, height: 576)
        ]

        for screen in displays {
            let layout = PlayerLayout(screen: screen)
            let frames = [
                layout.frame(in: screen, expanded: false),
                layout.frame(in: screen, expanded: true),
                layout.frame(in: screen, expanded: true, lyrics: true)
            ]

            for frame in frames {
                XCTAssertTrue(screen.contains(frame), "\(frame) should fit inside \(screen)")
                XCTAssertEqual(frame.midX, screen.midX, accuracy: 1)
            }
        }

        let laptopLayout = PlayerLayout(screen: laptop)
        let ultrawideLayout = PlayerLayout(screen: ultrawide)
        XCTAssertEqual(ultrawideLayout.compactWidth, laptopLayout.compactWidth)
        XCTAssertGreaterThan(ultrawideLayout.lyricsPlayerWidth, laptopLayout.lyricsPlayerWidth)
    }

    @MainActor
    func testDesktopPlayerPreservesItsDraggedPositionWhenExpanding() throws {
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let ultrawide = CGRect(x: -3440, y: -140, width: 3440, height: 1440)

        for screen in [laptop, ultrawide] {
            let visible = CGRect(x: screen.minX, y: screen.minY + 56,
                                 width: screen.width - 84, height: screen.height - 80)
            let defaultLayout = PlayerLayout(screen: screen, desktopVisibleFrame: visible)
            let corner = defaultLayout.frame(in: screen, expanded: false)
            XCTAssertEqual(corner.maxX, visible.maxX - 24)
            XCTAssertEqual(corner.minY, visible.minY + 24)

            let origin = CGPoint(x: visible.midX - 70, y: visible.midY + 50)
            let layout = PlayerLayout(screen: screen, desktopVisibleFrame: visible, desktopCompactOrigin: origin)
            let compact = layout.frame(in: screen, expanded: false)
            let full = layout.frame(in: screen, expanded: true)
            XCTAssertTrue(visible.contains(compact))
            XCTAssertEqual(compact.origin, origin)
            let offEdge = CGPoint(x: visible.maxX, y: visible.minY - 10)
            let clamped = PlayerLayout(screen: screen, desktopVisibleFrame: visible, desktopCompactOrigin: offEdge)
                .frame(in: screen, expanded: false)
            XCTAssertEqual(clamped.maxX, visible.maxX)
            XCTAssertEqual(clamped.minY, visible.minY)
            XCTAssertEqual(full, screen)
            XCTAssertEqual(layout.frame(in: screen, expanded: true, lyrics: true), screen)

            let bounds = CGRect(origin: .zero, size: full.size)
            let origins = try XCTUnwrap(layout.desktopCardOrigins(in: bounds))
            XCTAssertEqual(origins.compact.x + screen.minX, compact.midX)
            XCTAssertEqual(bounds.maxY - origins.compact.y + screen.minY, compact.minY)
            XCTAssertEqual(origins.expanded.x, bounds.midX)
            XCTAssertNil(layout.desktopCardOrigins(in: CGRect(origin: .zero, size: compact.size)))
        }
    }

    @MainActor
    func testTemporaryNowPlayingGapKeepsThePlayerMounted() async {
        let manager = PlaybackManager()
        manager.update(.init(title: "First track", isPlaying: true))
        manager.update(nil)
        manager.update(nil)
        XCTAssertEqual(manager.track?.title, "First track")

        manager.update(.init(title: "Next track", isPlaying: true))
        XCTAssertEqual(manager.track?.title, "Next track")

        try? await Task.sleep(for: .milliseconds(2700))
        XCTAssertEqual(manager.track?.title, "Next track", "The cancelled timeout must not clear the new track")

        let cleared = expectation(description: "Sustained Now Playing loss clears the player")
        let observer = manager.$track.dropFirst().sink { track in
            if track == nil { cleared.fulfill() }
        }
        defer { observer.cancel() }
        manager.update(nil)
        XCTAssertEqual(manager.track?.title, "Next track")
        await fulfillment(of: [cleared], timeout: 5)
        XCTAssertNil(manager.track)
    }

    @MainActor
    func testPlaybackClockAccountsForSampleAgeWithoutReportedRate() {
        let manager = PlaybackManager()
        let sample = (Date().timeIntervalSince1970 - 1) * 1_000_000
        manager.update(.init(title: "Track", isPlaying: true, durationMicros: 30_000_000,
                             elapsedTimeMicros: 4_000_000, timestampEpochMicros: sample))
        XCTAssertGreaterThanOrEqual(manager.position(), 5)
        let position = manager.position()
        manager.update(.init(title: "Track", isPlaying: false, durationMicros: 30_000_000))
        XCTAssertGreaterThanOrEqual(manager.position(), position)
        XCTAssertEqual(manager.position(at: ProcessInfo.processInfo.systemUptime + 1),
                       manager.position(), accuracy: 0.001)
    }

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // This is an example of a functional test case.
        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // Any test you write for XCTest can be annotated as throws and async.
        // Mark your test throws to produce an unexpected failure when your test encounters an uncaught error.
        // Mark your test async to allow awaiting for asynchronous code to complete. Check the results with assertions afterwards.
        // XCTest Documentation
        // https://developer.apple.com/documentation/xctest
    }

    func testPerformanceExample() throws {
        // This is an example of a performance test case.
        measure {
            // Put the code you want to measure the time of here.
        }
    }

}
