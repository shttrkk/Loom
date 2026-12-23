@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ReorderTests: XCTestCase {
    private let size = CGSize(width: 200, height: 160)
    private var events: [String] = []
    private var painted: [(name: String, at: CGPoint)] = []
    private var time = 0.0

    private static let rows = """
    state rows = ["a", "b", "c", "d"]
    state fixed = ""
    state busy = false
    state hidden = ""
    on list(next) { rows = next }
    on fix(row) { fixed = row }
    on wait() { busy = true }
    on hide(row) { hidden = row }
    """

    private static let row = """
    HStack { Image(row).frame(width: 40, height: 40); Text(row) }.frame(height: 40).fillWidth().hidden(row == hidden).moveDisabled(row == fixed)
    """

    private static let column = rows + "\nVStack(spacing: 0) { for row in rows key row { \(row) }.onMove { emit(\"move\", from, to) } }.busy(busy)"

    private func open(_ source: String = column, rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.clock.uptime = { 0 }
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.draw { name, canvas, rect in
            self.painted.append((name, canvas.t.apply(rect.origin)))
            return true
        }
        frame(screen)
        return screen
    }

    private func frame(_ screen: Screen, after delay: Double = 0) {
        time += delay
        painted = []
        screen.frame(size, scale: 1, time: time)
    }

    private func press(_ screen: Screen, _ x: Double, _ y: Double) { screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0) }

    private func drag(_ screen: Screen, _ x: Double, _ y: Double) {
        screen.move(CGPoint(x: x, y: y), held: true)
        frame(screen)
    }

    private func release(_ screen: Screen, _ x: Double, _ y: Double) {
        screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
        frame(screen)
    }

    private func settle(_ screen: Screen) {
        frame(screen, after: 1)
        frame(screen, after: 1)
    }

    private func order(_ screen: Screen) -> String { screen.accessNodes().sorted { $0.frame.minY < $1.frame.minY }.map(\.label).joined() }

    private func place(_ name: String) throws -> CGPoint { try XCTUnwrap(painted.last { $0.name == name }).at }

    func testDropReportsTheMoveOnceTheRowLands() throws {
        let screen = try open()
        press(screen, 100, 20)
        drag(screen, 100, 50)
        drag(screen, 100, 110)
        XCTAssertEqual(order(screen), "bcad")
        XCTAssertEqual(events, [])
        release(screen, 100, 110)
        frame(screen, after: 0.2)
        XCTAssertEqual(events, [])
        frame(screen, after: 0.1)
        XCTAssertEqual(events, ["move 0 2"])
        settle(screen)
        XCTAssertEqual(order(screen), "bcad")
        XCTAssertEqual(events, ["move 0 2"])
    }

    func testRowDroppedWhereItStartedReportsNothing() throws {
        let screen = try open()
        press(screen, 100, 100)
        drag(screen, 100, 60)
        XCTAssertEqual(order(screen), "acbd")
        drag(screen, 100, 100)
        XCTAssertEqual(order(screen), "abcd")
        release(screen, 100, 100)
        settle(screen)
        XCTAssertEqual(events, [])
    }

    func testRowLiftsOnlyWhenThePointerLeavesIt() throws {
        let screen = try open(Self.rows + "\nVStack(spacing: 0) { for row in rows key row { \(Self.row).onTap { emit(\"tap\", row) } }.onMove { emit(\"move\", from, to) } }")
        press(screen, 100, 2)
        drag(screen, 180, 38)
        XCTAssertEqual(try place("a").y, 0)
        screen.move(CGPoint(x: 100, y: 2), held: true)
        release(screen, 100, 2)
        XCTAssertEqual(events, ["tap a"])
        press(screen, 100, 2)
        drag(screen, 100, 41)
        release(screen, 100, 41)
        settle(screen)
        XCTAssertEqual(events, ["tap a", "move 0 1"])
    }

    func testLiftedRowFollowsThePointerAboveTheOthers() throws {
        let screen = try open(), x = try place("a").x
        press(screen, 100, 30)
        drag(screen, 100, 45)
        XCTAssertEqual(try place("a").y, 0, accuracy: 0.5)
        frame(screen, after: 0.3)
        XCTAssertEqual(try place("a"), CGPoint(x: x, y: 15))
        drag(screen, 150, 62)
        XCTAssertEqual(try place("a"), CGPoint(x: x, y: 32))
        XCTAssertEqual(painted.last?.name, "a")
        drag(screen, 150, -200)
        XCTAssertEqual(try place("a").y, 0)
    }

    func testLiftedRowReturnsFromItsPressScale() throws {
        let screen = try open(Self.rows + "\nVStack(spacing: 0) { for row in rows key row { \(Self.row).onTap { emit(\"tap\") }.pressScale(0.8) }.onMove { emit(\"move\", from, to) } }")
        let start = try place("a")
        press(screen, 100, 20)
        frame(screen, after: 0.5)
        XCTAssertGreaterThan(try place("a").x, start.x + 1)
        drag(screen, 100, 50)
        frame(screen, after: 0.5)
        XCTAssertEqual(try place("a"), CGPoint(x: start.x, y: 30))
        release(screen, 100, 50)
        settle(screen)
        XCTAssertEqual(try place("a"), CGPoint(x: start.x, y: 40))
        XCTAssertEqual(events, ["move 0 1"])
    }

    func testOtherRowsSlideIntoTheRoom() throws {
        let screen = try open()
        press(screen, 100, 20)
        drag(screen, 100, 50)
        XCTAssertEqual(try place("b").y, 40, accuracy: 0.5)
        frame(screen, after: 0.1)
        let halfway = try place("b").y
        XCTAssertGreaterThan(halfway, 0)
        XCTAssertLessThan(halfway, 40)
        frame(screen, after: 0.2)
        XCTAssertEqual(try place("b").y, 0)
        XCTAssertEqual(try place("c").y, 80)
    }

    func testDroppedRowGlidesToItsPlace() throws {
        let screen = try open()
        press(screen, 100, 20)
        drag(screen, 100, 50)
        frame(screen, after: 0.3)
        XCTAssertEqual(try place("a").y, 30)
        release(screen, 100, 50)
        XCTAssertEqual(try place("a").y, 30, accuracy: 0.5)
        frame(screen, after: 0.1)
        let halfway = try place("a").y
        XCTAssertGreaterThan(halfway, 30)
        XCTAssertLessThan(halfway, 40)
        settle(screen)
        XCTAssertEqual(try place("a").y, 40)
        XCTAssertEqual(painted.map(\.name), ["b", "a", "c", "d"])
    }

    func testNoFrameIsAskedForWhileTheRowRestsOrAfterItLands() throws {
        let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
        let session = LoomLayoutSession(document: try LoomCompiler.compile(Self.column), measurer: type)
        let painter = Painter(type: type, images: images), clock = Clock()
        clock.uptime = { 0 }
        let row = try XCTUnwrap(session.layout(in: size).children.first?.children.first)
        let reorder = try XCTUnwrap(Reorder(row, at: CGPoint(x: 100, y: 20), painter: painter, runtime: session.runtime, clock: clock, place: Painter.pose, layout: { _ = session.layout(in: self.size) }))
        painter.reorder = reorder
        func next(after delay: Double) -> Double? {
            time += delay
            clock.advance(to: time)
            painter.time = time
            let root = session.layout(in: size)
            painter.reorder?.sync(behind: .clear)
            return painter.paint(root, size: size, background: .clear)
        }
        XCTAssertNil(next(after: 0))
        XCTAssertTrue(reorder.drag(to: CGPoint(x: 100, y: 50), held: true))
        XCTAssertNotNil(next(after: 0.1))
        XCTAssertNil(next(after: 0.3))
        XCTAssertTrue(reorder.drop())
        XCTAssertNotNil(next(after: 0.1))
        XCTAssertNil(next(after: 0.3))
        XCTAssertNil(painter.reorder)
        XCTAssertNil(clock.next)
    }

    func testFixedRowsNeitherLiftNorGiveWay() throws {
        let nested = Self.rows + "\nVStack(spacing: 0) { for row in rows key row { if row != \"\" { \(Self.row) } }.onMove { emit(\"move\", from, to) } }"
        for source in [Self.column, nested] {
            let screen = try open(source)
            _ = screen.send("fix", [.string("c")])
            frame(screen)
            press(screen, 100, 100)
            drag(screen, 100, 10)
            XCTAssertEqual(order(screen), "abcd")
            XCTAssertEqual(try place("c").y, 80)
            release(screen, 100, 10)
            press(screen, 100, 20)
            drag(screen, 100, 150)
            XCTAssertEqual(order(screen), "bacd")
            release(screen, 100, 150)
            settle(screen)
            XCTAssertEqual(events, ["move 0 1"])
            events = []
        }
    }

    func testEscapePutsTheRowBack() throws {
        let screen = try open()
        press(screen, 100, 20)
        drag(screen, 100, 110)
        XCTAssertTrue(screen.reordering)
        screen.key("escape", modifiers: 0)
        XCTAssertFalse(screen.reordering)
        frame(screen)
        XCTAssertEqual(order(screen), "abcd")
        drag(screen, 100, 150)
        XCTAssertEqual(order(screen), "abcd")
        release(screen, 100, 150)
        settle(screen)
        XCTAssertEqual(events, [])
    }

    func testEscapeReachesAnEmbeddedScreenThePointerHasLeft() throws {
        let window = try open("Media(\"screen:child\").frame(width: 200, height: 160)"), child = try open()
        window.embedded = { $0 == "screen:child" ? child : nil }
        frame(window)
        press(window, 100, 20)
        drag(window, 100, 110)
        XCTAssertEqual(order(child), "bcad")
        window.exit()
        XCTAssertTrue(window.reordering)
        window.key("escape", modifiers: 0)
        XCTAssertFalse(window.reordering)
        frame(window)
        release(window, 100, 110)
        settle(window)
        XCTAssertEqual(order(child), "abcd")
        XCTAssertEqual(events, [])
    }

    func testRowThatBecomesBusyGoesBackButADropStillCounts() throws {
        let screen = try open()
        press(screen, 100, 20)
        drag(screen, 100, 50)
        release(screen, 100, 50)
        _ = screen.send("wait")
        settle(screen)
        XCTAssertEqual(events, ["move 0 1"])
        let other = try open()
        press(other, 100, 20)
        drag(other, 100, 50)
        XCTAssertEqual(order(other), "bacd")
        _ = other.send("wait")
        frame(other)
        XCTAssertEqual(order(other), "abcd")
        release(other, 100, 50)
        settle(other)
        XCTAssertEqual(events, ["move 0 1"])
    }

    func testRowHiddenUnderThePointerGoesBack() throws {
        let screen = try open()
        press(screen, 100, 20)
        drag(screen, 100, 110)
        XCTAssertEqual(order(screen), "bcad")
        _ = screen.send("hide", [.string("a")])
        frame(screen)
        release(screen, 100, 110)
        _ = screen.send("hide", [.string("")])
        settle(screen)
        XCTAssertEqual(order(screen), "abcd")
        XCTAssertEqual(events, [])
    }

    func testChangedListEndsTheDrag() throws {
        for next in ["dcba", "bcd", "abcde", ""] {
            let screen = try open()
            press(screen, 100, 20)
            drag(screen, 100, 50)
            XCTAssertEqual(order(screen), "bacd")
            _ = screen.send("list", [.list(next.map { .string(String($0)) })])
            frame(screen)
            XCTAssertEqual(order(screen), next)
            drag(screen, 100, 110)
            release(screen, 100, 110)
            settle(screen)
            XCTAssertEqual(order(screen), next)
            XCTAssertEqual(events, [])
        }
    }

    func testListChangedBeforeTheNextFrameIsLeftAlone() throws {
        for change in [{ (screen: Screen) in screen.move(CGPoint(x: 100, y: 110), held: true) }, { $0.key("escape", modifiers: 0) }] {
            let screen = try open()
            press(screen, 100, 20)
            drag(screen, 100, 50)
            XCTAssertEqual(order(screen), "bacd")
            _ = screen.send("list", [.list("xabcd".map { .string(String($0)) })])
            change(screen)
            frame(screen)
            XCTAssertEqual(order(screen), "xabcd")
            release(screen, 100, 110)
            settle(screen)
            XCTAssertEqual(order(screen), "xabcd")
            XCTAssertEqual(events, [])
        }
    }

    func testDragWithoutAReleaseIsUndone() throws {
        let screen = try open()
        press(screen, 100, 20)
        drag(screen, 100, 50)
        XCTAssertEqual(order(screen), "bacd")
        screen.move(CGPoint(x: 100, y: 60), held: false)
        frame(screen)
        XCTAssertEqual(order(screen), "abcd")
        press(screen, 100, 20)
        drag(screen, 100, 50)
        press(screen, 100, 150)
        frame(screen)
        XCTAssertEqual(order(screen), "abcd")
        release(screen, 100, 150)
        settle(screen)
        XCTAssertEqual(events, [])
    }

    func testNextPressFinishesTheLanding() throws {
        let screen = try open()
        press(screen, 100, 20)
        drag(screen, 100, 50)
        release(screen, 100, 50)
        XCTAssertEqual(events, [])
        press(screen, 100, 140)
        XCTAssertEqual(events, ["move 0 1"])
        drag(screen, 100, 90)
        release(screen, 100, 90)
        settle(screen)
        XCTAssertEqual(order(screen), "badc")
        XCTAssertEqual(events, ["move 0 1", "move 3 2"])
    }

    func testControlsInsideARowKeepTheirDrag() throws {
        let screen = try open("""
        state level = 0
        VStack(spacing: 0) {
            for row in ["a", "b", "c", "d"] key row { Slider(value: $level, min: 0, max: 100).frame(width: 200, height: 40).accessibilityLabel(row) }.onMove { emit("move", from, to) }
        }
        """)
        press(screen, 20, 20)
        drag(screen, 180, 70)
        release(screen, 180, 70)
        settle(screen)
        XCTAssertEqual(order(screen), "abcd")
        XCTAssertEqual(events, [])
        XCTAssertGreaterThan(try XCTUnwrap(screen.accessNodes().first?.range?.value), 80)
    }

    func testDragOfAViewAroundTheRowsComesFirst() throws {
        let screen = try open(Self.column + ".onDrag { emit(\"drag\", dy, ended) }")
        press(screen, 100, 38)
        drag(screen, 100, 40)
        XCTAssertTrue(screen.reordering)
        XCTAssertEqual(events, [])
        drag(screen, 100, 78)
        XCTAssertFalse(screen.reordering)
        XCTAssertEqual(order(screen), "abcd")
        release(screen, 100, 78)
        settle(screen)
        XCTAssertEqual(order(screen), "abcd")
        XCTAssertEqual(events, ["drag 40 false", "drag 40 true"])
    }

    func testRowWithItsOwnDragIsNotLifted() throws {
        for held in [false, true] {
            let move = held ? ".onMove(hold: true)" : ".onMove"
            let screen = try open(Self.rows + "\nVStack(spacing: 0) { for row in rows key row { \(Self.row).onDrag { emit(\"drag\", row, dy, ended) } }\(move) { emit(\"move\", from, to) } }")
            press(screen, 100, 20)
            drag(screen, 100, 30)
            drag(screen, 100, 20)
            frame(screen, after: 0.5)
            XCTAssertFalse(screen.reordering)
            drag(screen, 100, 70)
            XCTAssertFalse(screen.reordering)
            release(screen, 100, 70)
            settle(screen)
            XCTAssertEqual(order(screen), "abcd")
            XCTAssertEqual(events, ["drag a 10 false", "drag a 0 false", "drag a 50 false", "drag a 50 true"])
            events = []
        }
    }

    func testHeldRowsLiftAfterAPause() throws {
        let screen = try open(Self.column.replacingOccurrences(of: ".onMove {", with: ".onMove(hold: true) {"))
        press(screen, 100, 20)
        drag(screen, 100, 50)
        frame(screen, after: 0.4)
        drag(screen, 100, 60)
        XCTAssertEqual(order(screen), "abcd")
        release(screen, 100, 60)
        press(screen, 100, 20)
        frame(screen, after: 0.4)
        drag(screen, 100, 50)
        XCTAssertEqual(order(screen), "bacd")
        release(screen, 100, 50)
        settle(screen)
        XCTAssertEqual(events, ["move 0 1"])
    }

    func testRowsInALineMoveSideways() throws {
        let source = "HStack(spacing: 0) { for tab in [\"a\", \"b\", \"c\"] key tab { Image(tab).frame(width: 40, height: 40) }.onMove { emit(\"move\", from, to) } }.frame(width: 120, height: 40)"
        for (mirrored, step) in [(false, 1.0), (true, -1.0)] {
            let screen = try open(source, rightToLeft: mirrored), start = try place("a"), x = start.x + 20, y = start.y + 20
            press(screen, x, y)
            drag(screen, x + 30 * step, y)
            frame(screen, after: 0.3)
            XCTAssertEqual(try ["a", "b", "c"].map { try place($0).x - start.x }, [30 * step, 0, 80 * step])
            release(screen, x + 30 * step, y)
            settle(screen)
            XCTAssertEqual(try ["b", "a", "c"].map { try place($0).x - start.x }, [0, 40 * step, 80 * step])
            XCTAssertEqual(events, ["move 0 1"])
            events = []
        }
    }

    func testRowsOfDifferentHeightsKeepTheirPlacesUnderThePointer() throws {
        let rows = "for row in [\"a\", \"b\", \"c\"] key row { Text(row).frame(height: row == \"b\" ? 100 : 30).fillWidth() }.onMove { emit(\"move\", from, to) }"
        for source in ["VStack(spacing: 0) { \(rows) }", "ScrollView { List(spacing: 0) { \(rows) } }.frame(width: 200, height: 160)"] {
            let screen = try open(source)
            press(screen, 100, 15)
            for (y, expected) in [(35.0, "bac"), (90, "bac"), (125, "bac"), (140, "bca"), (60, "bac"), (20, "abc")] {
                drag(screen, 100, y)
                for _ in 0..<3 {
                    XCTAssertEqual(order(screen), expected)
                    frame(screen, after: 0.1)
                }
            }
            release(screen, 100, 20)
            settle(screen)
            XCTAssertEqual(events, [])
        }
    }

    func testOverlappingRowsComeToRest() throws {
        let rows = "for row in [\"a\", \"b\", \"c\"] key row { Text(row).frame(height: 40).fillWidth() }.onMove { emit(\"move\", from, to) }"
        for source in ["ScrollView { VStack(spacing: -10) { \(rows) } }.frame(width: 200, height: 160)", "ScrollView { List(spacing: -10) { \(rows) } }.frame(width: 200, height: 160)"] {
            let screen = try open(source)
            press(screen, 100, 5)
            for y in [45.0, 35, 32, 65, 62] {
                drag(screen, 100, y)
                let settled = order(screen)
                for _ in 0..<4 {
                    frame(screen, after: 0.1)
                    XCTAssertEqual(order(screen), settled)
                }
            }
            release(screen, 100, 62)
            settle(screen)
        }
    }

    func testRowsWithNothingToShowArePassedOver() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            for row in ["a", "x", "b", "c", "d"] key row { if row != "x" { Text(row).frame(height: 40).fillWidth() } }.onMove { emit("move", from, to) }
        }
        """)
        press(screen, 100, 20)
        drag(screen, 100, 70)
        XCTAssertEqual(order(screen), "bacd")
        drag(screen, 100, 20)
        XCTAssertEqual(order(screen), "abcd")
        release(screen, 100, 20)
        settle(screen)
        XCTAssertEqual(events, [])
        press(screen, 100, 60)
        drag(screen, 100, 10)
        release(screen, 100, 10)
        settle(screen)
        XCTAssertEqual(order(screen), "bacd")
        XCTAssertEqual(events, ["move 2 0"])
    }

    private static let long = """
    state rows = split("0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19", " ")
    ScrollView {
        List { for row in rows key row { HStack { Image(row).frame(width: 40, height: 40); Text(row) }.frame(height: 40).fillWidth() }.onMove { emit("move", from, to) } }
    }.frame(width: 200, height: 160)
    """

    func testListScrollsWhileTheRowIsPastItsEdge() throws {
        let screen = try open(Self.long)
        press(screen, 100, 20)
        drag(screen, 100, 100)
        for _ in 0..<40 { drag(screen, 100, 190) }
        drag(screen, 100, 150)
        frame(screen, after: 0.3)
        XCTAssertEqual(try place("19").y, 80)
        XCTAssertEqual(painted.last?.name, "0")
        XCTAssertEqual(try place("0").y, 130)
        release(screen, 100, 150)
        settle(screen)
        XCTAssertEqual(events, ["move 0 19"])
        XCTAssertEqual(try place("0").y, 120)
        events = []
        press(screen, 100, 140)
        for _ in 0..<40 { drag(screen, 100, -20) }
        frame(screen, after: 0.3)
        XCTAssertEqual(try place("0").y, 0)
        XCTAssertEqual(try place("1").y, 40)
        release(screen, 100, 20)
        settle(screen)
        XCTAssertEqual(events, ["move 19 0"])
    }

    func testLiftedRowStaysInViewWhenItsListIsScrolledAway() throws {
        let screen = try open("""
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 0) { for row in ["a", "b"] key row { Image(row).frame(width: 40, height: 40) }.onMove { emit("move", from, to) } }.clip()
                Rect().frame(width: 200, height: 2000)
            }
        }.frame(width: 200, height: 160)
        """)
        press(screen, 100, 20)
        for _ in 0..<10 { drag(screen, 100, 260) }
        drag(screen, 100, 100)
        frame(screen, after: 0.3)
        XCTAssertEqual(painted.map(\.name), ["a"])
        XCTAssertEqual(try place("a").y, 80)
        release(screen, 100, 100)
        settle(screen)
        XCTAssertEqual(events, ["move 0 1"])
    }

    private func openFixedEnds() throws -> Screen {
        try open("""
        state rows = split("\((0..<200).map(String.init).joined(separator: " "))", " ")
        ScrollView {
            List(spacing: 0) { for row in rows key row { HStack { Image(row).frame(width: 40, height: 40) }.frame(height: 40).fillWidth().moveDisabled(row == "0" || row == "199") }.onMove { emit("move", from, to) } }
        }.frame(width: 200, height: 160)
        """)
    }

    func testOneLongDragCrossesRowsThatWereNotBuiltUpToAFixedOne() throws {
        for (y, target) in [(-9000.0, 1), (9000, 198)] {
            let screen = try openFixedEnds()
            screen.scroll(CGPoint(x: 100, y: 80), dx: 0, dy: -4000, precise: true)
            settle(screen)
            XCTAssertEqual(try place("100").y, 0)
            press(screen, 100, 20)
            drag(screen, 100, 60)
            drag(screen, 100, y)
            release(screen, 100, y)
            settle(screen)
            XCTAssertEqual(events, ["move 100 \(target)"])
            events = []
        }
    }

    func testScreenReaderDoesNotPassAFixedRowThatWasNotBuilt() throws {
        let screen = try open("""
        ScrollView {
            List(spacing: 0) { for row in ["a", "b", "c", "d", "e", "f", "g", "h"] key row { Text(row).frame(height: 4000).fillWidth().moveDisabled(row != "a") }.onMove { emit("move", from, to) } }
        }.frame(width: 200, height: 160)
        """)
        let node = try XCTUnwrap(screen.accessNodes().first { $0.label == "a" })
        XCTAssertEqual(node.names, ["Move Down"])
        screen.perform(node, .named, value: 0, text: "")
        frame(screen)
        XCTAssertEqual(events, [])
        XCTAssertEqual(try XCTUnwrap(screen.accessNodes().first { $0.label == "a" }).frame.minY, 0)
    }

    func testScrolledListStaysInPlaceWhileItsTopRowMoves() throws {
        let screen = try open(Self.long)
        screen.scroll(CGPoint(x: 100, y: 80), dx: 0, dy: -200, precise: true)
        settle(screen)
        XCTAssertEqual(try place("5").y, 0)
        press(screen, 100, 20)
        drag(screen, 100, 60)
        frame(screen, after: 0.3)
        XCTAssertEqual(try ["6", "7", "8"].map { try place($0).y }, [0, 80, 120])
        release(screen, 100, 60)
        settle(screen)
        XCTAssertEqual(try ["6", "5", "7", "8"].map { try place($0).y }, [0, 40, 80, 120])
        XCTAssertEqual(events, ["move 5 6"])
    }

    func testScreenReaderMovesRows() throws {
        let screen = try open()
        _ = screen.send("fix", [.string("d")])
        frame(screen)
        XCTAssertEqual(screen.accessNodes().map(\.names), [["Move Down"], ["Move Up", "Move Down"], ["Move Up"], []])
        let node = screen.accessNodes()[1]
        screen.perform(node, .named, value: 1, text: "")
        frame(screen)
        XCTAssertEqual(order(screen), "acbd")
        XCTAssertEqual(events, ["move 1 2"])
        screen.perform(node, .named, value: 1, text: "")
        XCTAssertEqual(events, ["move 1 2"])
        screen.perform(try XCTUnwrap(screen.accessNodes().first { $0.label == "b" }), .named, value: 0, text: "")
        frame(screen)
        XCTAssertEqual(order(screen), "abcd")
        XCTAssertEqual(events, ["move 1 2", "move 2 1"])
    }

    func testScreenReaderKeepsTheActionsOfARow() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            for row in ["a", "b"] key row { Text(row).frame(height: 40).accessibilityAction(["Pin", "Mute"]) { emit("act", row, action) } }.onMove { emit("move", from, to) }
        }
        """)
        XCTAssertEqual(screen.accessNodes().map(\.names), [["Pin", "Mute", "Move Down"], ["Pin", "Mute", "Move Up"]])
        let node = screen.accessNodes()[0]
        screen.perform(node, .named, value: 1, text: "")
        screen.perform(node, .named, value: 2, text: "")
        XCTAssertEqual(events, ["act a 1", "move 0 1"])
    }
}
