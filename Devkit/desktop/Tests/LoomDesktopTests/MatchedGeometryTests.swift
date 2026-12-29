@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class MatchedGeometryTests: XCTestCase {
    private func stage(_ body: String, state: String = "state on = false", settings: String = "") throws -> PaintStage {
        let stage = try PaintStage("\(settings)\n\(state)\non turn() { withAnimation(1) { on = !on } }\nZStack(alignment: .topLeading) { \(body) }.fillWidth().fillHeight()")
        stage.session.flushed = { [transitions = stage.painter.transitions] in transitions.flushed($0, animation: $1) }
        stage.painter.follow(stage.session)
        return stage
    }

    private func find(_ id: String, _ stage: PaintStage) throws -> Element {
        func find(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(find).first }
        return try XCTUnwrap(find(stage.session.runtime.root), id)
    }

    private func look(_ stage: PaintStage, _ id: String = "new") throws -> Shown { stage.painter.shown(try find(id, stage)).look }

    private func change(_ stage: PaintStage, _ on: Bool = true, at time: Double) -> Double? {
        stage.session.runtime.set("on", .bool(on))
        return stage.frame(time)
    }

    private func check(_ frame: CGRect, _ x: Double, _ y: Double, _ width: Double, _ height: Double, line: UInt = #line) {
        for (value, wanted) in [(frame.minX, x), (frame.minY, y), (frame.width, width), (frame.height, height)] {
            XCTAssertEqual(Double(value), wanted, accuracy: 0.01, line: line)
        }
    }

    private static let swap = """
    if on { ZStack(alignment: .topLeading) { Rect().fill("#0000ff").frame(width: 80, height: 60).cornerRadius(20).matchedGeometry("m").animation("linear", duration: 1).id("new") }.margin(leading: 100, top: 40) }
    else { Rect().fill("#0000ff").frame(width: 40, height: 20).cornerRadius(4).margin(leading: 10, top: 20).matchedGeometry("m").animation("linear", duration: 1).id("old") }
    """

    func testAPictureMovesWithoutItsPadding() throws {
        let picture = "Image(\"\").matchedGeometry(\"m\").animation(\"linear\", duration: 1)"
        let stage = try stage("""
        if on { \(picture).frame(width: 100, height: 70).padding(leading: 20, top: 10).margin(leading: 100, top: 40).id("new") }
        else { \(picture).frame(width: 60, height: 40).padding(leading: 20, top: 20).id("old") }
        """)
        _ = stage.frame(0)
        XCTAssertNotNil(change(stage, at: 1))
        check(try look(stage).frame, 20, 20, 40, 20)
        XCTAssertNotNil(stage.frame(1.5))
        check(try look(stage).frame, 70, 35, 60, 40)
        XCTAssertNil(stage.frame(2))
        check(try look(stage).frame, 120, 50, 80, 60)
    }

    func testScaledAndShiftedViewsStartWhereTheOldOneWasSeen() throws {
        let body = "if on { ZStack(alignment: .topLeading) { Rect().frame(width: 20, height: 20).offset(x: 5).matchedGeometry(\"m\").animation(\"linear\", duration: 1).id(\"new\") }.frame(width: 50, height: 50).scale(2).margin(leading: 50, top: 50) } else { Rect().frame(width: 40, height: 20).scale(0.5).matchedGeometry(\"m\") }"
        let stage = try stage(body)
        _ = stage.frame(0)
        _ = change(stage, at: 1)
        check(try look(stage).frame, -12.5, -10, 10, 5)
    }

    func testAPictureTakenBetweenFramesDoesNotChangeWhereTheMoveStarts() throws {
        let stage = try stage(Self.swap)
        _ = stage.frame(0)
        let old = try find("old", stage), painter = stage.painter
        painter.betweenFrames(embed: nil) { painter.draw(old, painter.look(old), Canvas(t: .translation(300, 300)), Area(CGRect(x: 0, y: 0, width: 400, height: 400)), raised: true) }
        _ = change(stage, at: 1)
        check(try look(stage).frame, -90, -20, 40, 20)
    }

    private static let square = "Rect().fill(\"#ff0000\").frame(width: 40, height: 40)"

    func testTransitionsPlayWhenThereIsNothingToMoveOutOfOrNoAnimation() throws {
        let square = Self.square, fades = ".matchedGeometry(\"m\").transition(\"fade/1/linear|fade/1/linear\")", faded = "\(square).opacity(0.5)"
        let alone = try stage("if on { \(square)\(fades).animation(\"linear\", duration: 1) }")
        _ = alone.frame(0)
        _ = change(alone, at: 1)
        XCTAssertEqual(try alone.shot(1.5), try stage(faded).shot(0))
        _ = alone.frame(2)
        _ = change(alone, false, at: 3)
        XCTAssertEqual(try alone.shot(3.5), try stage(faded).shot(0))
        let crossing = try stage("if on { \(square).margin(leading: 100)\(fades) } else { \(square)\(fades) }")
        _ = crossing.frame(0)
        _ = change(crossing, at: 1)
        XCTAssertEqual(try crossing.shot(1.5), try stage("\(faded)\n\(square).margin(leading: 100).opacity(0.5)").shot(0))
    }

    func testAFlightAndAMoveOfTheSameViewEndTogether() throws {
        let size = CGSize(width: 200, height: 160)
        let screen = try Screen(document: LoomCompiler.compile("""
        state on = false
        ZStack(alignment: .topLeading) {
            if on { Rect().fill("#0000ff").frame(width: 80, height: 60).margin(leading: 100, top: 40).matchedGeometry("m").flightTarget("m", hold: 0.3).animation("linear", duration: 0.5).id("new") }
            else { Rect().fill("#0000ff").frame(width: 40, height: 20).matchedGeometry("m").flightSource("m") }
        }.fillWidth().fillHeight()
        """), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        Desktop.screen = screen
        defer { Desktop.screen = nil }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.launchFlight("m"))
        screen.runtime.set("on", .bool(true))
        for time in stride(from: 1, through: 3, by: 0.1) { screen.frame(size, scale: 1, time: time) }
        XCTAssertNil(screen.painter.wake)
        XCTAssertEqual(screen.elementFrame("new"), CGRect(x: 100, y: 40, width: 80, height: 60))
    }

    func testADocumentCanCloseInTheMiddleOfAMove() throws {
        weak var gone: Painter?
        try { () throws -> Void in
            let stage = try stage(Self.swap)
            _ = stage.frame(0)
            _ = change(stage, at: 1)
            _ = stage.frame(1.3)
            gone = stage.painter
        }()
        XCTAssertNil(gone)
    }
}
