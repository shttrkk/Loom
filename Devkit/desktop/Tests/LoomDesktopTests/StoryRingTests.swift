@testable import LoomDesktop
import LoomCompiler
import XCTest

final class StoryRingTests: XCTestCase {
    private func shot(_ arguments: String, side: Int = 48, dark: Bool = false, rightToLeft: Bool = false) throws -> Data {
        let source = "StoryRing(\(arguments)).frame(width: \(side), height: \(side))"
        let size = CGSize(width: CGFloat(side), height: CGFloat(side))
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        if dark { screen.repaint(dark: true) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["story.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testLiveDrawsOneRedRingEvenWithThreeStories() throws {
        let red = try shot("count: 1, unseen: 1, colors: [\"#FF0000\"]")
        XCTAssertEqual(try shot("count: 3, unseen: 3, live: true, liveColors: [\"#FF0000\"]"), red)
        XCTAssertNotEqual(try shot("count: 3, unseen: 3, colors: [\"#FF0000\"]"), red)
        XCTAssertNotEqual(try shot("count: 3, unseen: 3, live: true"), red)
        XCTAssertEqual(try shot("count: 3, live: true, close: true, liveColors: \"#FF0000\", seenWidth: 2, lineWidth: 4"), red)
    }

    func testCloseFriendsUseTheirOwnColorsAndOneWidthForAllSegments() throws {
        let normal = try shot("count: 3, unseen: 1"), close = try shot("count: 3, unseen: 1, close: true")
        XCTAssertNotEqual(normal, close)
        XCTAssertEqual(try shot("count: 3, unseen: 1, colors: [\"#7CD636\", \"#26B470\"]"), close)
        let custom = try shot("count: 3, unseen: 1, close: true, closeColors: [\"accent\"], seen: [\"red\"], lineWidth: 3")
        XCTAssertEqual(try shot("count: 3, unseen: 1, active: false, colors: \"accent\", seen: \"red\", seenWidth: 3", rightToLeft: true), custom)
        XCTAssertNotEqual(try shot("count: 3, unseen: 1, colors: \"accent\", lineWidth: 3"), custom)
    }

    func testTheMiddleColorOfAGradientIsVisible() throws {
        let solid = try shot("count: 1, unseen: 1, colors: [\"red\", \"red\"]")
        XCTAssertNotEqual(try shot("count: 1, unseen: 1, colors: [\"red\", \"blue\", \"red\"]"), solid)
    }

    func testRoundedAndNarrowlySpacedStoriesHaveContinuousOutlines() throws {
        let circle = try shot("count: 1, unseen: 1"), rounded = try shot("count: 3, unseen: 1, rounded: true")
        XCTAssertNotEqual(rounded, circle)
        XCTAssertEqual(try shot("count: 1, active: true, rounded: true"), rounded)
        XCTAssertEqual(try shot("count: 3, unseen: 1, spacing: 0.6"), circle)
        let spaced = try shot("count: 3, unseen: 1, spacing: 0.7")
        XCTAssertNotEqual(spaced, circle)
        XCTAssertNotEqual(spaced, try shot("count: 3, unseen: 1"))
    }

    func testSegmentsNeedRoomAndStopAtFiftyStories() throws {
        let circle = try shot("count: 1, unseen: 1", side: 96)
        XCTAssertNotEqual(try shot("count: 49, unseen: 49", side: 96), circle)
        XCTAssertEqual(try shot("count: 50, unseen: 1", side: 96), circle)
        XCTAssertEqual(try shot("count: 49, unseen: 1"), try shot("count: 1, unseen: 1"))
    }

    func testInvalidValuesAndEmptyColorsFallBackToTheRingDefaults() throws {
        XCTAssertEqual(try shot("count: -2, unseen: 5, seen: []", dark: true), try shot("count: 1, seen: \"secondary@0.5\"", dark: true))
        XCTAssertEqual(try shot("count: \"1e300\", unseen: \"1e300\", lineWidth: \"nan\", colors: []"), try shot("count: 1, unseen: 1"))
        XCTAssertEqual(try shot("count: 3, unseen: 9, spacing: \"inf\""), try shot("count: 3, unseen: 3"))
        XCTAssertEqual(try shot("count: 3, unseen: 1, lineWidth: 48"), try shot("count: 1, seenWidth: -5"))
    }
}
