@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class VoiceBlobTests: XCTestCase {
    private struct Stage {
        private let session: LoomLayoutSession
        private let painter: Painter

        init(_ source: String) throws {
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
            painter = Painter(type: type, images: images)
        }

        func set(_ slot: String, _ value: Value) { session.runtime.set(slot, value) }

        func nextFrame(at time: Double) -> Double? {
            let size = CGSize(width: 200, height: 200)
            painter.time = time
            return painter.paint(session.layout(in: size), size: size, background: .clear)
        }
    }

    private func assertEqual(_ a: [CGPoint], _ b: [CGPoint], line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        for (a, b) in zip(a, b) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-9, line: line)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-9, line: line)
        }
    }

    func testFramesStopAfterTheRingsFold() throws {
        let stage = try Stage("""
        state speaking = false
        VoiceBlob(level: 0.5, animated: speaking).frame(width: 60, height: 60)
        """)
        XCTAssertNil(stage.nextFrame(at: 0))
        stage.set("speaking", .bool(true))
        XCTAssertNotNil(stage.nextFrame(at: 1))
        XCTAssertNotNil(stage.nextFrame(at: 50))
        stage.set("speaking", .bool(false))
        XCTAssertNotNil(stage.nextFrame(at: 51))
        XCTAssertNotNil(stage.nextFrame(at: 51.5))
        XCTAssertNil(stage.nextFrame(at: 51.7))
    }

    func testABlobWithoutRingsMovesOnlyWithItsLevel() throws {
        let stage = try Stage("""
        state level = 0
        VoiceBlob(level: level, animated: true, blobs: [[0.5, 1], [0, 0], [0, 0]]).frame(width: 60, height: 60)
        """)
        XCTAssertNil(stage.nextFrame(at: 0))
        stage.set("level", .double(1))
        XCTAssertNotNil(stage.nextFrame(at: 1))
        XCTAssertNotNil(stage.nextFrame(at: 1.5))
        XCTAssertNil(stage.nextFrame(at: 2.5))
    }

    func testTheLevelGlidesAndStaysWhereTheBlobStopped() {
        let blob = VoiceBlob(seed: 1), reached = 1 - pow(0.9, 10.0)
        blob.update(0, max: 0.3, animated: true, at: 0)
        blob.update(0.3, max: 0.3, animated: true, at: 1)
        XCTAssertEqual(blob.level(at: 1), 0)
        XCTAssertEqual(blob.level(at: 1 + 1.0 / 60), 0.1, accuracy: 1e-9)
        XCTAssertEqual(blob.level(at: 3), 1)
        blob.update(0, max: 0.3, animated: false, at: 1 + 10.0 / 60)
        XCTAssertEqual(blob.level(at: 9), reached, accuracy: 1e-9)
        blob.update(0, max: 0.3, animated: true, at: 10)
        XCTAssertEqual(blob.level(at: 10), reached, accuracy: 1e-9)
        XCTAssertEqual(blob.level(at: 12), 0)
    }

    func testTheRingsSpringOutAndFoldBack() {
        let blob = VoiceBlob(seed: 1)
        blob.update(0, max: 1, animated: false, at: 0)
        XCTAssertEqual(blob.spread(at: 0), 0)
        blob.update(0, max: 1, animated: true, at: 1)
        XCTAssertEqual(blob.spread(at: 1), 0.1, accuracy: 1e-9)
        XCTAssertGreaterThan((0..<60).map { blob.spread(at: 1 + Double($0) / 100) }.max() ?? 0, 1.01)
        XCTAssertEqual(blob.spread(at: 1.6), 1, accuracy: 1e-9)
        blob.update(0, max: 1, animated: false, at: 2)
        XCTAssertEqual(blob.spread(at: 2), 1, accuracy: 1e-9)
        XCTAssertEqual(blob.spread(at: 2.6), 0.1, accuracy: 1e-9)
    }

    func testTheRingsKeepTheirShapeThroughAStopAndAStart() {
        let blob = VoiceBlob(seed: 1)
        blob.update(0, max: 1, animated: true, at: 0)
        let moving = blob.rings[0].outline(at: 0.3)
        for point in moving { XCTAssertTrue((0.4...0.5).contains(hypot(point.x, point.y))) }
        blob.update(0, max: 1, animated: false, at: 0.3)
        assertEqual(blob.rings[0].outline(at: 5), moving)
        blob.update(0, max: 1, animated: true, at: 6)
        assertEqual(blob.rings[0].outline(at: 6), moving)
        XCTAssertNotEqual(blob.rings[0].outline(at: 6.3), moving)
    }

    func testALoudCycleIsShortAndALongPauseTakesOneTurn() {
        let blob = VoiceBlob(seed: 1)
        blob.update(1, max: 1, animated: true, at: 0)
        XCTAssertEqual(blob.rings[0].duration, 1.0 / 7, accuracy: 1e-9)
        let end = blob.rings[0].outline(at: 1)
        blob.update(1, max: 1, animated: true, at: 0.15)
        XCTAssertEqual(blob.rings[0].duration, 1 / 1.5, accuracy: 1e-9)
        assertEqual(blob.rings[0].outline(at: 1.0 / 7), end)
        let last = blob.rings[0].outline(at: 1)
        blob.update(1, max: 1, animated: true, at: 100_000)
        assertEqual(blob.rings[0].outline(at: 100_000), last)
        XCTAssertNotEqual(blob.rings[0].outline(at: 100_000.3), last)
    }

    func testBrokenLevelsAndRangesStayInBounds() {
        for (value, limit, expected) in [(Double.nan, 1, 0), (.infinity, 1, 1), (-1, 1, 0), (0.5, 0, 0.5), (0.5, .nan, 0.5), (.infinity, .infinity, 0), (9, 3, 1)] as [(Double, Double, Double)] {
            let blob = VoiceBlob(seed: 1)
            blob.update(value, max: limit, animated: true, at: 0)
            XCTAssertEqual(blob.level(at: 5), expected, "\(value) of \(limit)")
        }
        let broken = Value.list([.list([.double(0.5)]), .list([.string("x"), .double(0.6)]), .list([.double(1e300), .double(-2)])])
        XCTAssertEqual(VoiceBlob.Reach.read(broken), [.init(least: 0.5, most: 0.5), .init(least: 0.7, most: 0.6), .init(least: 10, most: 0)])
        XCTAssertEqual(VoiceBlob.Reach.read(.list([.list([.double(.nan), .double(.infinity)]), .null, .int(3)])), VoiceBlob.Reach.usual)
        XCTAssertEqual(VoiceBlob.Reach.read(.list([.int(1)])), VoiceBlob.Reach.usual)
    }
}
