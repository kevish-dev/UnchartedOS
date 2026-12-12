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
