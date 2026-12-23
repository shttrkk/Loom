@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class MotionTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100)

    private final class Stage {
        let screen: Screen
        var size: CGSize
        private var seen: [String: (frame: CGRect, alpha: Double)] = [:]

        init(_ source: String, size: CGSize, state: [String: Value] = [:]) throws {
            self.size = size
            screen = try Screen(document: try LoomCompiler.compile(source), title: "", size: size, state: state)
            screen.draw { [unowned self] name, canvas, rect in
                seen[name] = (canvas.t.bounds(rect), canvas.alpha)
                return true
            }
            show(0)
        }

        func show(_ time: Double) {
            seen = [:]
            screen.frame(size, scale: 1, time: time)
        }

        func click(_ x: Double, _ y: Double) {
            screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
        }

        func frame(_ name: String) -> CGRect { seen[name]?.frame ?? .null }
        func alpha(_ name: String) -> Double { seen[name]?.alpha ?? -1 }
        var top: CGFloat { seen.values.map(\.frame.minY).min() ?? .infinity }
        var bottom: CGFloat { seen.values.map(\.frame.maxY).max() ?? -.infinity }
    }

    private func stage(_ source: String) throws -> Stage { try Stage(source, size: size) }

    private func assert(_ value: CGFloat, _ expected: Double, _ accuracy: Double = 0.001, line: UInt = #line) {
        XCTAssertEqual(Double(value), expected, accuracy: accuracy, line: line)
    }

    private static let row = """
    state on = false
    HStack(spacing: 0, alignment: .leading) {
        Image("wide").frame(width: on ? 120 : 20, height: 20).opacity(on ? 0.5 : 1)
        Image("next").frame(width: 20, height: 20)
        Spacer()
    }.fillWidth().fillHeight()
    """

    func testAnAnimatedUpdateMovesEveryView() throws {
        let stage = try stage(Self.row + ".onTap { withAnimation(1) { on.toggle() } }")
        stage.click(100, 50)
        stage.show(1)
        assert(stage.frame("wide").width, 20)
        assert(stage.frame("next").minX, 20)
        stage.show(1.5)
        assert(stage.frame("wide").minX, 0)
        assert(stage.frame("wide").width, 88.46, 0.1)
        assert(stage.frame("next").minX, 88.46, 0.1)
        XCTAssertEqual(stage.alpha("wide"), 0.658, accuracy: 0.001)
        stage.show(2)
        assert(stage.frame("wide").width, 120)
        XCTAssertEqual(stage.alpha("wide"), 0.5)
    }

    func testOtherUpdatesLandAtOnce() throws {
        let stage = try stage(Self.row + ".onTap { withAnimation(1) { on.toggle() } }")
        stage.screen.show(["on": .bool(true)])
        stage.show(1)
        assert(stage.frame("wide").width, 120)
        stage.size.width = 300
        stage.screen.change(1) { $0.set("on", .bool(false)) }
        stage.show(2)
        assert(stage.frame("wide").width, 20)
    }

    func testAHostAnimatesItsOwnChange() throws {
        let stage = try stage(Self.row)
        stage.screen.change(1) { $0.set("on", .bool(true)) }
        stage.show(1)
        assert(stage.frame("wide").width, 20)
        stage.show(2)
        assert(stage.frame("wide").width, 120)
    }

    func testAViewAnimatesItsOwnChanges() throws {
        let stage = try stage("""
        state on = false
        ZStack(alignment: .topLeading) {
            Image("own").frame(width: 20, height: 20).offset(x: on ? 100 : 0).scale(on ? 0.5 : 1).animation(duration: 1, curve: "linear", delay: 1)
            Image("plain").frame(width: 20, height: 20).offset(x: on ? 100 : 0)
        }.fillWidth().fillHeight()
        """)
        stage.screen.show(["on": .bool(true)])
        stage.show(1)
        assert(stage.frame("own").minX, 0)
        assert(stage.frame("plain").minX, 100)
        stage.show(1.9)
        assert(stage.frame("own").midX, 10)
        stage.show(2.5)
        assert(stage.frame("own").midX, 60)
        assert(stage.frame("own").width, 15)
        stage.show(3)
        assert(stage.frame("own").midX, 110)
    }

    func testAnInterruptedAnimationGoesOnFromTheScreen() throws {
        let stage = try stage("""
        state x = 0
        ZStack(alignment: .topLeading) { Image("box").frame(width: 20, height: 20).offset(x: x).animation(duration: 1, curve: "linear") }.fillWidth().fillHeight()
        """)
        stage.screen.show(["x": .int(100)])
        stage.show(1)
        stage.screen.show(["x": .int(0)])
        stage.show(1.4)
        assert(stage.frame("box").minX, 40)
        stage.show(1.9)
        assert(stage.frame("box").minX, 20)
        stage.show(2.4)
        assert(stage.frame("box").minX, 0)
    }

    func testAChangeAppliedBetweenFramesAnimates() throws {
        let stage = try stage("""
        state x = 0
        ZStack(alignment: .topLeading) {
            KeyEntry(text: "", selection: [0, 0]).frame(width: 200, height: 40).onChange { if newValue.kind == "insert" { withAnimation(1) { x = x + 50 } } }
            Image("box").frame(width: 20, height: 20).offset(x: x)
        }.fillWidth().fillHeight()
        """)
        var session: UInt32 = 0
        stage.screen.onFieldSync = { field, _ in session = field?.session ?? session }
        stage.click(100, 30)
        stage.show(0)
        for text in ["1", "2"] { stage.screen.edit(0, session: session, range: nil, text: text, selected: nil) }
        for (time, x) in [(0, 0.0), (1, 100)] {
            stage.show(time)
            assert(stage.frame("box").minX, x)
        }
    }

    func testAnInstantChangeGivesARunningAnimationANewEnd() throws {
        let stage = try stage("""
        state x = 0
        ZStack(alignment: .topLeading) { Image("box").frame(width: 20, height: 20).offset(x: x) }.fillWidth().fillHeight()
        """)
        stage.screen.change(1) { $0.set("x", .int(100)) }
        stage.show(1)
        stage.show(1.5)
        assert(stage.frame("box").minX, 68.5, 0.1)
        stage.screen.show(["x": .int(200)])
        stage.show(1.5)
        assert(stage.frame("box").minX, 137, 0.1)
        stage.show(2)
        assert(stage.frame("box").minX, 200)
    }

    func testAViewStaysUnderThePointerThatMovesIt() throws {
        let stage = try stage("""
        state x = 0
        ZStack(alignment: .topLeading) { Image("box").frame(width: 20, height: 20).offset(x: x).animation(duration: 1, curve: "linear") }.fillWidth().fillHeight()
            .onDrag { x = ended ? 0 : dx }.onScroll { x = x + dy }.onMagnify { x = 50 * magnification }
        """)
        let middle = CGPoint(x: 100, y: 50)
        stage.screen.down(middle, button: 0, clicks: 1, modifiers: 0)
        for x in [40.0, 80] {
            stage.screen.move(CGPoint(x: 100 + x, y: 50), held: true)
            stage.show(1)
            assert(stage.frame("box").minX, x)
        }
        stage.screen.up(CGPoint(x: 180, y: 50), button: 0, clicks: 1, modifiers: 0)
        for (time, x) in [(2, 80), (2.5, 40), (3, 0)] {
            stage.show(time)
            assert(stage.frame("box").minX, x)
        }
        stage.screen.scroll(middle, dx: 0, dy: 30, precise: true)
        stage.show(4)
        assert(stage.frame("box").minX, 30)
        stage.screen.pinch(middle, by: 0, .began)
        stage.screen.pinch(middle, by: 1, .changed)
        stage.show(5)
        assert(stage.frame("box").minX, 50)
    }

    func testASpringOvershoots() throws {
        let stage = try stage("""
        state x = 0
        ZStack(alignment: .topLeading) { Image("box").frame(width: 20, height: 20).offset(x: x).animation(spring: 0.5, bounce: 0.5) }.fillWidth().fillHeight()
        """)
        stage.screen.show(["x": .int(100)])
        stage.show(1)
        stage.show(1.29)
        assert(stage.frame("box").minX, 116.3, 0.1)
        stage.show(5)
        assert(stage.frame("box").minX, 100)
    }

    func testClicksUseTheFinalLayout() throws {
        let stage = try stage("""
        state on = false
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 40).onTap { emit("tap") }.offset(x: on ? 100 : 0).animation(1)
        }.fillWidth().fillHeight()
        """)
        var taps = 0
        stage.screen.emitted = { _, _ in taps += 1; return true }
        stage.screen.show(["on": .bool(true)])
        stage.show(1)
        stage.click(20, 20)
        XCTAssertEqual(taps, 0)
        stage.click(120, 20)
        XCTAssertEqual(taps, 1)
    }

    func testOnlyAViewThatWasShownAnimates() throws {
        let stage = try stage("""
        state area = ["width": 0]
        state late = false
        state entered = false
        VStack(spacing: 0, alignment: .leading) {
            Rect().fillWidth().frame(height: 10).geometry($area).onAppear { withAnimation(1) { entered = true } }
            Image("measured").frame(width: area.width / 2, height: 10).animation(1)
            Image("entering").frame(width: 10, height: 10).offset(x: entered ? 100 : 0)
            if late { Image("late").frame(width: 10, height: 10).animation(1) }
            Spacer()
        }.fillWidth().fillHeight()
        """)
        assert(stage.frame("measured").width, 100)
        assert(stage.frame("entering").minX, 0)
        stage.screen.show(["late": .bool(true)])
        stage.show(0.5)
        assert(stage.frame("measured").width, 100)
        assert(stage.frame("entering").minX, 68.46, 0.1)
        assert(stage.frame("late").minY, 30)
        stage.show(1)
        assert(stage.frame("entering").minX, 100)
    }

    func testAViewMovesInFromOutsideWithItsContent() throws {
        let stage = try stage("""
        state on = false
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Image("inner").frame(width: 20, height: 20).opacity(on ? 1 : 0.2).animation(duration: 1, curve: "linear")
            }.frame(width: 40, height: 40).offset(x: on ? 0 : -200).animation(duration: 1, curve: "linear")
        }.fillWidth().fillHeight()
        """)
        XCTAssertTrue(stage.frame("inner").isNull)
        stage.screen.show(["on": .bool(true)])
        stage.show(1)
        XCTAssertTrue(stage.frame("inner").isNull)
        stage.show(1.75)
        assert(stage.frame("inner").minX, -50)
        XCTAssertEqual(stage.alpha("inner"), 0.8, accuracy: 0.001)
    }

    func testAMovingViewStaysOnScreenWhenItsParentIsOutside() throws {
        for (change, middle) in [(".offset(x: on ? 0 : -400)", 110.0), (".scale(on ? 1 : 41)", 410), (".frame(width: on ? 20 : 820)", 110)] {
            let stage = try stage("""
            state on = false
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topTrailing) {
                    Image("inner").frame(width: 20, height: 20)\(change).animation(duration: 1, curve: "linear")
                }.frame(width: 20, height: 20).offset(x: 400)
            }.fillWidth().fillHeight()
            """)
            XCTAssertLessThan(stage.frame("inner").minX, 1, change)
            stage.screen.show(["on": .bool(true)])
            stage.show(1)
            stage.show(1.25)
            XCTAssertEqual(Double(stage.frame("inner").midX), middle, accuracy: 0.001, change)
        }
    }

    func testAViewShownAgainDoesNotGoOnAnimating() throws {
        let stage = try stage("""
        state x = 0
        state away = false
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) { Image("box").frame(width: 20, height: 20).offset(x: x).animation(duration: 10) }.hidden(away)
        }.fillWidth().fillHeight()
        """)
        stage.screen.show(["x": .int(100)])
        stage.show(1)
        stage.screen.show(["away": .bool(true)])
        stage.show(2)
        XCTAssertFalse(stage.screen.rest())
        stage.screen.show(["away": .bool(false)])
        stage.show(3)
        assert(stage.frame("box").minX, 100)
    }

    func testAMeasuredViewFollowsAResize() throws {
        let stage = try stage("""
        state area = ["width": 0]
        VStack(spacing: 0, alignment: .leading) {
            Rect().fillWidth().frame(height: 10).geometry($area)
            Image("half").frame(width: area.width / 2, height: 10).animation(duration: 1)
        }.fillWidth().fillHeight()
        """)
        assert(stage.frame("half").width, 100)
        stage.size.width = 300
        stage.show(1)
        assert(stage.frame("half").width, 150)
    }

    func testHandlersRunInTheFirstFrameWhileGeometryKeepsChanging() throws {
        let stage = try stage("""
        state area = ["width": 0]
        state entered = false
        VStack(alignment: .leading) {
            Rect().frame(width: area.width + 1, height: 10).geometry($area).onAppear { entered = true }
            if entered { Image("entered").frame(width: 10, height: 10) }
        }
        """)
        assert(stage.frame("entered").width, 10)
    }

    func testReducedMotionFollowsTheDocument() throws {
        defer { LoomStandardLibrary.reduceMotionOverride = nil }
        for (reduced, x) in [(true, 100.0), (false, 0)] {
            LoomStandardLibrary.reduceMotionOverride = reduced
            let stage = try stage("""
            import motion
            state reduce = false from motion.reduced()
            state on = false
            ZStack(alignment: .topLeading) { Image("box").frame(width: 20, height: 20).offset(x: on ? 100 : 0).animation(duration: reduce ? 0 : 1) }.fillWidth().fillHeight()
            """)
            stage.screen.show(["on": .bool(true)])
            stage.show(1)
            assert(stage.frame("box").minX, x)
        }
    }

    func testUnusableTimingsLandAtOnce() throws {
        for timing in ["duration: 0", "duration: -1", "duration: 0 / 0", "duration: 1, delay: 1 / 0", "stiffness: 0 / 0, damping: 1, mass: 0"] {
            let stage = try stage("""
            state on = false
            ZStack(alignment: .topLeading) { Image("box").frame(width: 20, height: 20).offset(x: on ? 100 : 0).animation(\(timing)) }.fillWidth().fillHeight()
            """)
            stage.screen.show(["on": .bool(true)])
            stage.show(1)
            stage.show(100)
            assert(stage.frame("box").minX, 100)
        }
    }

    private static func list(_ anchor: String = "") -> String {
        """
        state rows = []
        ScrollView\(anchor) { List(spacing: 0) { for row in rows key row.id { Image("\\(row.id)").fillWidth().frame(height: row.height).id("row-\\(row.id)") } } }.fillWidth().fillHeight()
        """
    }

    private func rows(_ ids: Range<Int>, growing: Int? = nil) -> Value {
        .list(ids.map { .record(["id": .int($0), "height": .int($0 == growing ? 60 : 40)]) })
    }

    func testRowsKeepTheirPlaceWhenOthersAreInsertedAbove() throws {
        let stage = try Stage(Self.list(), size: size, state: ["rows": rows(10..<40)])
        stage.screen.scroll(CGPoint(x: 100, y: 50), dx: 0, dy: -200, precise: true)
        stage.show(1)
        assert(stage.frame("16").minY, 40)
        stage.screen.change(1) { $0.set("rows", self.rows(8..<40)) }
        for time in [2, 2.5, 3] {
            stage.show(time)
            assert(stage.frame("16").minY, 40)
        }
    }

    func testAListAtItsEndSlidesUpToANewRow() throws {
        let stage = try Stage(Self.list("(anchor: .bottom)"), size: size, state: ["rows": rows(0..<20)])
        assert(stage.frame("19").minY, 60)
        stage.screen.change(1) { $0.set("rows", self.rows(0..<21)) }
        stage.show(1)
        assert(stage.frame("19").minY, 60)
        assert(stage.frame("20").minY, 100)
        stage.show(1.5)
        assert(stage.frame("20").minY - stage.frame("19").minY, 40)
        assert(stage.frame("20").minY, 72.6, 0.1)
        stage.show(2)
        assert(stage.frame("20").minY, 60)
        stage.screen.change(1) { $0.set("rows", self.rows(0..<21, growing: 20)) }
        for time in [3, 3.5, 4] {
            stage.show(time)
            assert(stage.frame("20").minY, stage.frame("19").maxY)
        }
        assert(stage.frame("20").minY, 40)
    }

    func testScrollingTakesOverASlidingList() throws {
        let stage = try Stage(Self.list("(anchor: .bottom)"), size: size, state: ["rows": rows(0..<20)])
        stage.screen.change(1) { $0.set("rows", self.rows(0..<21)) }
        stage.show(1)
        stage.show(1.5)
        let y = stage.frame("20").minY
        assert(y, 72.6, 0.1)
        stage.screen.scroll(CGPoint(x: 100, y: 50), dx: 0, dy: 10, precise: true)
        for time in [1.5, 1.75, 2] {
            stage.show(time)
            assert(stage.frame("20").minY, Double(y) + 10)
        }
    }

    func testAListSlidesOnlyOverRowsItHas() throws {
        for (count, row, y) in [(22, "19", 60.0), (40, "38", 70)] {
            let stage = try Stage(Self.list("(anchor: .bottom)"), size: size, state: ["rows": rows(0..<20)])
            stage.screen.change(1) { $0.set("rows", self.rows(0..<count)) }
            for time in stride(from: 1, through: 2, by: 0.125) {
                stage.show(time)
                if time == 1 { assert(stage.frame(row).minY, y) }
                XCTAssertLessThanOrEqual(stage.top, 0)
                XCTAssertGreaterThanOrEqual(stage.bottom, 100)
            }
            assert(stage.frame("\(count - 1)").minY, 60)
        }
    }

    func testAListKeepsUpWithRowsThatComeQuickly() throws {
        let stage = try Stage(Self.list("(anchor: .bottom)"), size: size, state: ["rows": rows(0..<20)])
        for step in 1...20 {
            stage.screen.change(1) { $0.set("rows", self.rows(0..<20 + 2 * step)) }
            stage.show(1 + Double(step) / 20)
            XCTAssertLessThanOrEqual(stage.top, 0)
            XCTAssertGreaterThanOrEqual(stage.bottom, 100)
        }
        stage.show(3)
        assert(stage.frame("59").minY, 60)
    }

    func testAReusedRowStartsWithoutAnAnimation() throws {
        let stage = try Stage("""
        state rows = []
        state faded = false
        ScrollView { List(spacing: 0) { for row in rows key row { Image("\\(row)").fillWidth().frame(height: 40).opacity(faded ? 0.5 : 1) } } }.fillWidth().fillHeight()
        """, size: size, state: ["rows": .list((0..<100).map { .int($0) })])
        stage.screen.change(1) { $0.set("faded", .bool(true)) }
        stage.show(1)
        assert(stage.alpha("1"), 1)
        stage.screen.scroll(CGPoint(x: 100, y: 50), dx: 0, dy: -2000, precise: true)
        stage.show(1.5)
        for row in 50..<52 { assert(stage.alpha("\(row)"), 0.5) }
        XCTAssertFalse(stage.screen.rest())
    }

    func testAnEmbeddedScreenTakesItsFinalSizeAtOnce() throws {
        let window = try Stage("""
        state on = false
        ZStack(alignment: .topLeading) { Media("screen:child").frame(width: on ? 200 : 100, height: 100).animation(duration: 1, curve: "linear") }.fillWidth().fillHeight()
        """, size: size)
        let child = try Stage("HStack(spacing: 0) { Spacer(); Image(\"end\").frame(width: 20, height: 20) }.fillWidth().fillHeight().onTap { emit(\"tap\") }", size: size)
        var sizes: [CGFloat] = [], taps = 0
        child.screen.resized = { sizes.append($0.width) }
        child.screen.emitted = { _, _ in taps += 1; return true }
        window.screen.embedded = { $0 == "screen:child" ? child.screen : nil }
        window.show(1)
        window.screen.show(["on": .bool(true)])
        for time in [2, 2.25, 2.5] { window.show(time) }
        XCTAssertEqual(sizes, [100, 200])
        window.click(180, 50)
        XCTAssertEqual(taps, 1)
    }

    private func painted(_ source: String) throws -> (Painter, LoomLayoutSession) {
        let document = try LoomCompiler.compile(source)
        let images = try Images(icons: nil, media: nil), type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: images)
        let painter = Painter(type: type, images: images)
        painter.motion.study(document)
        return (painter, LoomLayoutSession(document: document, measurer: type, visibleRowsOnly: true))
    }

    private func wake(_ painter: Painter, _ session: LoomLayoutSession, at time: Double) -> Double? {
        painter.paint(painter.motion.layout(session, in: size, at: time, painter.palette), size: size, background: .clear)
    }

    func testFramesAreAskedForOnlyWhileSomethingMoves() throws {
        let (painter, session) = try painted("state on = false\nRect().frame(width: 20, height: 20).offset(x: on ? 100 : 0).animation(duration: 1, delay: 2)")
        XCTAssertNil(wake(painter, session, at: 0))
        session.runtime.set("on", .bool(true))
        XCTAssertEqual(wake(painter, session, at: 1), 2)
        XCTAssertEqual(try XCTUnwrap(wake(painter, session, at: 2.5)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(wake(painter, session, at: 3.5), 1.0 / 60)
        XCTAssertNil(wake(painter, session, at: 4))
        XCTAssertTrue(painter.motion.resting)
    }

    func testCornersAndColorsMove() throws {
        let (painter, session) = try painted("""
        state on = false
        Rect().fill(on ? "#0000ff" : "#ff0000").cornerRadius(on ? 999 : 0).border(on ? "#00ff00" : "#000000", width: on ? 5 : 1)
            .animation(duration: 1, curve: "linear").colorAnimation(duration: 2, curve: "linear")
        """)
        func look(_ time: Double) throws -> Appearance {
            _ = wake(painter, session, at: time)
            return try XCTUnwrap(painter.motion.shown(session.runtime.root, painter.palette))
        }
        _ = wake(painter, session, at: 0)
        session.runtime.set("on", .bool(true))
        XCTAssertEqual(try look(1).fill, Ink(1, 0, 0))
        let half = try look(1.5)
        XCTAssertEqual(half.radii, Radii(25))
        XCTAssertEqual(half.border, 3)
        XCTAssertEqual(half.fill, Ink(0.75, 0, 0.25))
        XCTAssertEqual(half.line, Ink(0, 0.25, 0))
        XCTAssertEqual(try look(2).fill, Ink(0.5, 0, 0.5))
        _ = wake(painter, session, at: 3)
        XCTAssertTrue(painter.motion.resting)
    }

    func testAFillFadesInFromNothingInItsOwnColor() throws {
        let (painter, session) = try painted("state on = false\nZStack {}.frame(width: 40, height: 40).background(on ? \"#ff0000\" : nil).animation(duration: 1, curve: \"linear\")")
        _ = wake(painter, session, at: 0)
        session.runtime.set("on", .bool(true))
        _ = wake(painter, session, at: 1)
        _ = wake(painter, session, at: 1.25)
        XCTAssertEqual(painter.motion.shown(session.runtime.root, painter.palette)?.fill, Ink(1, 0, 0, 0.25))
    }
}
