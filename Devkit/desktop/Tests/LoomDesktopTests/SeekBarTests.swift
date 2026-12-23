@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class SeekBarTests: XCTestCase {
    private var sessions: [LoomLayoutSession] = []

    private func element(_ slider: String, rightToLeft: Bool = false) throws -> Element {
        let type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: Images(icons: nil, media: nil))
        let session = LoomLayoutSession(document: try LoomCompiler.compile("VStack { \(slider).frame(width: 200, height: 20).id(\"bar\") }"), measurer: type)
        session.engine.rightToLeft = rightToLeft
        sessions.append(session)
        var found: Element?
        session.layout(in: CGSize(width: 200, height: 20)).forEachDescendant { if $0.style.id == "bar" { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func bar(_ options: String, lineWidth: String = "5", padding: String = "", scale: CGFloat = 1, rightToLeft: Bool = false) throws -> SeekBar {
        try XCTUnwrap(SeekBar(element("Slider(0.5, min: 0, max: 1, lineWidth: \(lineWidth)).linear(\(options))\(padding)", rightToLeft: rightToLeft), scale: scale))
    }

    func testTheTrackFollowsTheAlignmentAndThePadding() throws {
        XCTAssertEqual(try bar("[:]").track, CGRect(x: 0, y: 15, width: 200, height: 5))
        XCTAssertEqual(try bar("[\"align\": \"top\"]").track, CGRect(x: 0, y: 0, width: 200, height: 5))
        XCTAssertEqual(try bar("[\"align\": \"center\"]", padding: ".padding(h: 20)").track, CGRect(x: 20, y: 7, width: 160, height: 5))
        XCTAssertEqual(try bar("[\"align\": \"center\"]", scale: 2).track.minY, 7.5)
        XCTAssertNil(SeekBar(try element("Slider(0.5, lineWidth: 5)")))
        XCTAssertNil(SeekBar(try element("Slider(0.5, lineWidth: 5, vertical: true).linear([:])")))
    }

    func testOnlyRangesAroundThePositionAndALaterPreviewAreShown() throws {
        let bar = try bar("[\"align\": \"top\", \"ranges\": [[0, 0.3], [0.4, 0.9], [0.5, 2], [0.9, 0.4], [1]], \"fetching\": 0.25, \"preview\": 0.75]")
        let fills = bar.fills(value: 0.5)
        XCTAssertEqual(fills.loaded, [CGRect(x: 0, y: 0, width: 50, height: 5), CGRect(x: 80, y: 0, width: 100, height: 5), CGRect(x: 100, y: 0, width: 100, height: 5)])
        XCTAssertEqual(fills.preview, CGRect(x: 0, y: 0, width: 150, height: 5))
        XCTAssertEqual(fills.progress, CGRect(x: 0, y: 0, width: 100, height: 5))
        XCTAssertNil(bar.fills(value: 0.8).preview)
        XCTAssertEqual(bar.fills(value: 0.1).loaded.count, 2)
    }

    func testTheProgressEndsOnAPixelAndCanKeepAMinimum() throws {
        XCTAssertEqual(try bar("[:]").fills(value: 0.1234).progress.width, 24)
        XCTAssertEqual(try bar("[:]", scale: 2).fills(value: 0.1234).progress.width, 24.5)
        XCTAssertEqual(try bar("[:]").fills(value: 0).progress.width, 0)
        XCTAssertEqual(try bar("[\"minimum\": true]").fills(value: 0).progress.width, 5)
        XCTAssertEqual(try bar("[:]").fills(value: 0.5, played: 0.1234).progress.width, 24.68, accuracy: 0.001)
    }

    func testTheScrubberStaysInsideUnlessTheBarPlays() throws {
        let bar = try bar("[:]"), image = CGSize(width: 10, height: 12)
        XCTAssertEqual(bar.frame(ofScrubber: image, value: 0), CGRect(x: 0, y: 4, width: 10, height: 12))
        XCTAssertEqual(bar.frame(ofScrubber: image, value: 0.5).minX, 95)
        XCTAssertEqual(bar.frame(ofScrubber: image, value: 1).minX, 190)
        XCTAssertEqual(bar.frame(ofScrubber: image, value: 0.5, played: 1).minX, 195)
    }

    func testARightToLeftBarKeepsItsPaddingOnTheLeadingSide() throws {
        XCTAssertEqual(try bar("[:]", padding: ".padding(leading: 40)", rightToLeft: true).track, CGRect(x: 40, y: 15, width: 160, height: 5))
    }

    func testBrokenNumbersKeepEveryPartInsideTheTrack() throws {
        let huge = "1" + String(repeating: "0", count: 300)
        let bar = try bar("[\"align\": \"top\", \"fetching\": \(huge), \"preview\": -1, \"radius\": \(huge), \"ranges\": [[-5, \(huge)]]]")
        let fills = bar.fills(value: 0.5)
        XCTAssertEqual(fills.loaded, [bar.track, bar.track])
        XCTAssertNil(fills.preview)
        XCTAssertEqual(try self.bar("[:]", lineWidth: "-3").track.height, 0)
        XCTAssertEqual(bar.fraction(at: .nan), 0)
        XCTAssertEqual(bar.fraction(at: 1e300), 1)
    }

    func testAPlaybackMovesWithTheTimeAndStopsAtItsEnd() throws {
        func run(_ fields: [String: Value], uptime: Double = 0) throws -> Playbacks.Run { try XCTUnwrap(Playbacks.Run(.record(fields), at: 5, uptime: uptime)) }
        let song = try run(["duration": .int(100), "offset": .int(20), "speed": .double(2)])
        XCTAssertEqual(song.played(at: 5), 0.2)
        XCTAssertEqual(song.played(at: 15), 0.4)
        XCTAssertEqual(song.played(at: 500), 1)
        XCTAssertEqual(song.wait(at: 5, steps: 200), 0.25)
        XCTAssertNil(song.wait(at: 45, steps: 200))
        XCTAssertEqual(try run(["duration": .int(100), "begin": .int(990)], uptime: 1000).played(at: 5), 0.1)
        XCTAssertEqual(try run(["duration": .int(100), "begin": .int(1003)], uptime: 1000).wait(at: 5, steps: 200), 3)
        let paused = try run(["duration": .int(100), "offset": .int(20), "speed": .int(0)])
        XCTAssertEqual(paused.played(at: 500), 0.2)
        XCTAssertNil(paused.wait(at: 5, steps: 200))
        for broken in [["duration": Value.int(0)], ["duration": .double(.infinity)], ["duration": .int(9), "offset": .double(.nan)], [:]] {
            XCTAssertNil(Playbacks.Run(.record(broken), at: 0, uptime: 0))
        }
    }

    func testASmallCorrectionKeepsTheRunningPlayback() throws {
        let start = try XCTUnwrap(Playbacks.Run(.record(["duration": .int(100), "seek": .int(1)]), at: 0, uptime: 0))
        func next(_ offset: Double, seek: Int = 1, speed: Double = 1) throws -> Playbacks.Run {
            try XCTUnwrap(Playbacks.Run(.record(["duration": .int(100), "offset": .double(offset), "seek": .int(seek), "speed": .double(speed)]), at: 10, uptime: 10))
        }
        XCTAssertTrue(start.continues(as: try next(10.1), at: 10))
        XCTAssertFalse(start.continues(as: try next(10.3), at: 10))
        XCTAssertFalse(start.continues(as: try next(10.1, seek: 2), at: 10))
        XCTAssertFalse(start.continues(as: try next(10.1, speed: 2), at: 10))
        XCTAssertFalse(start.continues(as: try XCTUnwrap(Playbacks.Run(.record(["duration": .int(100), "offset": .double(99.9), "seek": .int(1)]), at: 100, uptime: 100)), at: 100))
    }

    func testAPlaybackWithoutABeginKeepsItsStart() throws {
        let bar = try element("Slider(0.5, lineWidth: 5).linear([:]).playback([\"duration\": 100])"), playbacks = Playbacks()
        XCTAssertEqual(playbacks.run(of: bar, at: 10, uptime: 50)?.played(at: 10), 0)
        XCTAssertEqual(playbacks.run(of: bar, at: 40, uptime: 80)?.played(at: 40), 0.3)
        XCTAssertNil(playbacks.run(of: try element("Slider(0.5, lineWidth: 5).linear([:])"), at: 40, uptime: 80))
    }

    func testABarThatWaitsForTheReleasePlaysOnlyOutsideADrag() throws {
        let bar = try element("Slider(0.5, lineWidth: 5).linear([\"live\": false]).playback([\"duration\": 100])"), runtime = try XCTUnwrap(sessions.last).runtime
        let images = try Images(icons: nil, media: nil), painter = Painter(type: try Typesetter(palette: Palette(file: nil, name: "Day"), images: images), images: images)
        XCTAssertNotNil(painter.playback(of: bar))
        XCTAssertFalse(painter.scrubbing.track(bar, to: CGPoint(x: 150, y: 10), began: true, in: runtime))
        XCTAssertNil(painter.playback(of: bar))
        XCTAssertEqual(painter.sliderFraction(bar), 0.75)
        painter.scrubbing.release(bar, cancelled: false, in: runtime) {}
        XCTAssertNotNil(painter.playback(of: bar))
    }

    func testARightToLeftBarReportsAndSeeksWhatIsOnScreen() throws {
        let size = CGSize(width: 200, height: 20)
        for width in [false, true] {
            let screen = try Screen(document: LoomCompiler.compile("""
            Slider(0.5, min: 0, max: 1, lineWidth: 5).linear(["live": false, "scrubUsesControlWidth": \(width)]).frame(width: 200, height: 20)
                .onScrub { emit("scrub", phase, value) }.onChange { emit("seek", newValue) }
            """), title: "", size: size, state: [:], rightToLeft: true)
            var events: [String] = []
            screen.emitted = { name, args in
                events.append(([name] + args.map(\.text)).joined(separator: " "))
                return true
            }
            screen.frame(size, scale: 1, time: 0)
            screen.move(CGPoint(x: 50, y: 10), held: false)
            XCTAssertEqual(events, ["scrub hover 0.75"])
            screen.down(CGPoint(x: 50, y: 10), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: 50, y: 10), button: 0, clicks: 1, modifiers: 0)
            XCTAssertTrue(events.contains("seek 0.75"))
        }
    }

    func testADragFollowsTheWholeTrack() throws {
        let size = CGSize(width: 200, height: 20)
        let screen = try Screen(document: LoomCompiler.compile("""
        Slider(0.5, min: 0, max: 10, lineWidth: 5).linear([:]).padding(leading: 100).frame(width: 200, height: 20).onChange { emit("seek", newValue) }
        """), title: "", size: size, state: [:])
        var values: [String] = []
        screen.emitted = { _, args in
            values.append(args.map(\.text).joined())
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        screen.down(CGPoint(x: 125, y: 10), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 175, y: 10), held: true)
        XCTAssertEqual(values.last, "7.5")
        screen.move(CGPoint(x: 100, y: 10), held: true)
        XCTAssertEqual(values.last, "0")
    }
}
