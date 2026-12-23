@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ScrollIndicatorTests: XCTestCase {
    private let size = CGSize(width: 300, height: 240)
    private let content = CGPoint(x: 100, y: 100), strip = CGPoint(x: 295, y: 100)
    private var uptime = 0.0
    private var events: [String] = []

    private func list(_ modifiers: String = "", rows: String = "count") -> String {
        """
        state count = 60
        ScrollView { VStack(spacing: 0) { for i in range(\(rows)) { Rect().frame(height: 40).fillWidth().onTap { emit("row", i) } } } }.fillWidth().fillHeight()\(modifiers)
        """
    }

    private func open(_ source: String, size: CGSize? = nil) throws -> Screen {
        let size = size ?? self.size
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.clock.uptime = { self.uptime }
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func scroll(in screen: Screen, at p: CGPoint? = nil) throws -> Element {
        try XCTUnwrap(screen.hit(p ?? content) { $0.kind == .scroll }?.element)
    }

    private func aim(_ screen: Screen, at p: CGPoint, time: Double = 0) {
        screen.move(p, held: false)
        screen.frame(size, scale: 1, time: time)
    }

    private func click(_ screen: Screen, _ p: CGPoint, modifiers: UInt32 = 0) {
        screen.down(p, button: 0, clicks: 1, modifiers: modifiers)
        screen.up(p, button: 0, clicks: 1, modifiers: modifiers)
    }

    func testThePointerAtTheEdgeShowsTheIndicatorUntilItLeaves() throws {
        let screen = try open(list()), scroll = try scroll(in: screen)
        aim(screen, at: content)
        XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 0), 0)
        aim(screen, at: strip, time: 1)
        XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 60), 1)
        aim(screen, at: content, time: 1)
        XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 1.8), 1)
        XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 2.05), 0.5, accuracy: 0.001)
        XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 2.3), 0)
    }

    func testAScrollAfterAnIdlePauseShowsTheIndicator() throws {
        for step in [{ $0.scroll(self.content, dx: 0, dy: -40, precise: false) }, { $0.key("down", modifiers: 0) }] as [(Screen) -> Void] {
            uptime = 0
            let screen = try open(list()), scroll = try scroll(in: screen)
            uptime = 10
            step(screen)
            screen.frame(size, scale: 1, time: 10)
            XCTAssertEqual(scroll.scrollOffset.y, 40)
            XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 10), 1)
        }
    }

    func testDraggingTheThumbScrollsTheContent() throws {
        let screen = try open(list()), scroll = try scroll(in: screen)
        let track = try XCTUnwrap(ScrollIndicator.Track(scroll))
        aim(screen, at: strip)
        screen.down(CGPoint(x: 295, y: 14), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        screen.move(CGPoint(x: 20, y: 14 + (track.length - track.thumb) / 2), held: true)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset / 2, accuracy: 0.01)
        screen.show(["count": .int(120)])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(scroll.maxScrollOffset, 4560)
        screen.exit()
        screen.move(CGPoint(x: 295, y: 900), held: true)
        XCTAssertEqual(scroll.scrollOffset.y, 4560)
        screen.move(CGPoint(x: 295, y: -900), held: true)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        screen.up(content, button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 100, y: 200), held: true)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertNil(screen.indicator.hovered)
        XCTAssertEqual(events, [])
    }

    func testALostReleaseEndsTheDrag() throws {
        let screen = try open(list()), scroll = try scroll(in: screen)
        aim(screen, at: strip)
        screen.down(CGPoint(x: 295, y: 14), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 295, y: 200), held: false)
        XCTAssertFalse(screen.indicator.isPressed)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testAClickOnTheTrackMovesByAPageAndOptionJumpsThere() throws {
        let screen = try open(list()), scroll = try scroll(in: screen)
        aim(screen, at: strip)
        click(screen, CGPoint(x: 295, y: 200))
        XCTAssertEqual(scroll.scrollOffset.y, 216)
        click(screen, CGPoint(x: 295, y: 200))
        XCTAssertEqual(scroll.scrollOffset.y, 432)
        click(screen, CGPoint(x: 295, y: 4))
        XCTAssertEqual(scroll.scrollOffset.y, 216)
        click(screen, CGPoint(x: 295, y: 4))
        click(screen, CGPoint(x: 295, y: 120), modifiers: 4)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset / 2, accuracy: 0.01)
        XCTAssertEqual(events, [])
    }

    func testAnIndicatorThatIsNotOnScreenLeavesThePressToTheContent() throws {
        let screen = try open(list()), scroll = try scroll(in: screen)
        click(screen, strip)
        XCTAssertEqual(events, ["row 2"])
        screen.exit()
        XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 0), 0)
        aim(screen, at: strip)
        click(screen, strip)
        XCTAssertEqual(events, ["row 2"])
        XCTAssertEqual(scroll.scrollOffset.y, 216)
    }

    func testAControlAboveTheEdgeKeepsItsPress() throws {
        let rows = "ScrollView { VStack(spacing: 0) { for i in range(60) { Button(\"\\(i)\").frame(height: 40).fillWidth() } } }.fillWidth().fillHeight()"
        for action in ["onTap", "onDrag"] {
            events = []
            let screen = try open("ZStack(alignment: .topTrailing) { \(rows); Rect().frame(width: 40, height: 40).\(action) { emit(\"over\") } }.fillWidth().fillHeight()")
            let corner = CGPoint(x: 295, y: 20)
            aim(screen, at: corner)
            XCTAssertNil(screen.indicator.hovered)
            screen.down(corner, button: 0, clicks: 1, modifiers: 0)
            if action == "onDrag" { screen.move(CGPoint(x: 295, y: 30), held: true) }
            screen.up(corner, button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(Set(events), ["over"])
            aim(screen, at: strip)
            XCTAssertNotNil(screen.indicator.hovered)
        }
    }

    func testDraggingAnElementOverTheEdgeShowsNoIndicator() throws {
        let screen = try open("ScrollView { VStack(spacing: 0) { for i in range(60) { Rect().frame(height: 40).fillWidth().onDrag { emit(\"drag\") } } } }.fillWidth().fillHeight()")
        aim(screen, at: content)
        screen.down(content, button: 0, clicks: 1, modifiers: 0)
        screen.move(strip, held: true)
        XCTAssertEqual(events, ["drag"])
        XCTAssertNil(screen.indicator.hovered)
        screen.up(strip, button: 0, clicks: 1, modifiers: 0)
        aim(screen, at: strip)
        XCTAssertNotNil(screen.indicator.hovered)
    }

    func testAHiddenIndicatorTakesNoHoverOrPress() throws {
        let screen = try open("state shown = false\n" + list(".scrollIndicators(shown)")), scroll = try scroll(in: screen)
        screen.scroll(content, dx: 0, dy: -40, precise: false)
        XCTAssertEqual(scroll.scrollOffset.y, 40)
        XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 0), 0)
        aim(screen, at: strip)
        XCTAssertNil(screen.indicator.hovered)
        click(screen, strip)
        XCTAssertEqual(events, ["row 3"])
        screen.show(["shown": .bool(true)])
        screen.frame(size, scale: 1, time: 0.1)
        aim(screen, at: content, time: 0.1)
        aim(screen, at: strip, time: 0.1)
        XCTAssertEqual(screen.indicator.opacity(of: scroll, at: 0.1), 1)
    }

    func testTheMouseUsesTheTrackInsideTheScrollerInsets() throws {
        let screen = try open(list(".contentInsets(top: 80, bottom: 40).scrollerInsets(top: 80, bottom: 40)")), scroll = try scroll(in: screen)
        aim(screen, at: CGPoint(x: 295, y: 60))
        XCTAssertNil(screen.indicator.hovered)
        aim(screen, at: strip)
        screen.down(CGPoint(x: 295, y: 94), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 295, y: 186), held: true)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 0.01)
        XCTAssertEqual(ScrollIndicator.Track(scroll)?.thumbFrame(at: scroll.scrollOffset.y).maxY, 198)
        screen.up(CGPoint(x: 295, y: 186), button: 0, clicks: 1, modifiers: 0)
        click(screen, CGPoint(x: 295, y: 90))
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset - 96, accuracy: 0.01)
    }

    func testContentThatFitsAndTracksWithoutRoomHaveNoIndicator() throws {
        XCTAssertNil(ScrollIndicator.Track(try scroll(in: open(list(rows: "6")))))
        XCTAssertNil(ScrollIndicator.Track(try scroll(in: open(list(".scrollerInsets(top: 118, bottom: 118)")))))
        let short = try scroll(in: open(list(".scrollerInsets(top: 110, bottom: 110)"))), track = try XCTUnwrap(ScrollIndicator.Track(short))
        XCTAssertEqual(track.thumbFrame(at: short.maxScrollOffset), CGRect(x: 292, y: 112, width: 6, height: 16))
    }

    func testAThumbWithoutRoomToMoveKeepsTheContentInPlace() throws {
        let screen = try open(list(".scrollerInsets(top: 110, bottom: 110)")), scroll = try scroll(in: screen)
        aim(screen, at: CGPoint(x: 295, y: 120))
        screen.key("end", modifiers: 0)
        screen.down(CGPoint(x: 295, y: 120), button: 0, clicks: 1, modifiers: 0)
        XCTAssertTrue(screen.indicator.isPressed)
        screen.move(CGPoint(x: 20, y: 60), held: true)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset)
    }

    func testTheMouseTakesTheIndicatorBeforeTheNextFrameButATapDoesNot() throws {
        let screen = try open(list()), scroll = try scroll(in: screen)
        func wheel() {
            screen.scroll(content, dx: 0, dy: -40, precise: false)
            screen.frame(size, scale: 1, time: 0)
            screen.exit()
        }
        wheel()
        click(screen, strip)
        XCTAssertEqual(events, ["row 3"])
        screen.exit()
        wheel()
        screen.move(strip, held: false)
        click(screen, CGPoint(x: 295, y: 200))
        XCTAssertEqual(events, ["row 3"])
        XCTAssertEqual(scroll.scrollOffset.y, 296)
        let idle = try open(list())
        idle.move(strip, held: false)
        click(idle, CGPoint(x: 295, y: 200))
        XCTAssertEqual(events, ["row 3"])
        XCTAssertEqual(try self.scroll(in: idle).scrollOffset.y, 216)
    }

    func testAShortOverflowLeavesTheThumbRoomToMove() throws {
        let screen = try open("ScrollView { Rect().frame(width: 100, height: 244) }.fillWidth().fillHeight()"), scroll = try scroll(in: screen)
        aim(screen, at: strip)
        screen.down(strip, button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 295, y: 110), held: true)
        XCTAssertEqual(scroll.scrollOffset.y, 4)
    }

    func testAnInnerListWithAHiddenIndicatorKeepsItsEdge() throws {
        let inner = "ScrollView { VStack(spacing: 0) { for i in range(60) { Rect().frame(height: 40).fillWidth().onTap { emit(\"row\", i) } } } }.scrollIndicators(false).frame(width: 300, height: 200)"
        let screen = try open("ScrollView { VStack(spacing: 0) { \(inner); Rect().frame(width: 10, height: 2000) } }.fillWidth().fillHeight()")
        aim(screen, at: strip)
        XCTAssertNil(screen.indicator.hovered)
        click(screen, strip)
        XCTAssertEqual(events, ["row 2"])
        aim(screen, at: CGPoint(x: 295, y: 220))
        XCTAssertNotNil(screen.indicator.hovered)
    }

    func testANewWidthMovesTheIndicatorAwayFromAStillPointer() throws {
        let screen = try open(list())
        aim(screen, at: strip)
        XCTAssertNotNil(screen.indicator.hovered)
        screen.frame(CGSize(width: 400, height: 240), scale: 1, time: 1)
        XCTAssertNil(screen.indicator.hovered)
    }

    func testTheThumbStaysLongEnoughToGrabInALongLazyList() throws {
        let screen = try open("""
        ScrollView { List { for i in range(20000) key i { Rect().frame(height: 30 + i % 3 * 20).fillWidth() } } }.fillWidth().fillHeight()
        """)
        let scroll = try scroll(in: screen)
        XCTAssertEqual(ScrollIndicator.Track(scroll)?.thumb, 24)
        aim(screen, at: strip)
        screen.down(CGPoint(x: 295, y: 14), button: 0, clicks: 1, modifiers: 0)
        for (step, y) in [60, 140, 239, 240].enumerated() {
            screen.move(CGPoint(x: 295, y: y), held: true)
            screen.frame(size, scale: 1, time: Double(step))
        }
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 0.5)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 500_000)
    }

    func testAnIndicatorInAnEmbeddedScreenTakesTheMouse() throws {
        let child = try open(list()), window = try Screen(document: LoomCompiler.compile("VStack(spacing: 0) { Rect().frame(width: 300, height: 60); Media(\"screen:child\").frame(width: 300, height: 240) }"), title: "", size: size, state: [:])
        let size = CGSize(width: 300, height: 300)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 295, y: 160), held: false)
        window.frame(size, scale: 1, time: 0)
        click(window, CGPoint(x: 295, y: 260))
        XCTAssertEqual(try scroll(in: child).scrollOffset.y, 216)
        window.down(CGPoint(x: 295, y: 160), button: 0, clicks: 1, modifiers: 0)
        window.move(CGPoint(x: 295, y: 170), held: true)
        XCTAssertTrue(child.indicator.isPressed)
        window.exit()
        window.move(CGPoint(x: 100, y: 30), held: false)
        window.frame(size, scale: 1, time: 1)
        XCTAssertFalse(child.indicator.isPressed)
        XCTAssertNil(child.indicator.hovered)
    }

    func testAnIndicatorAboveAnEmbeddedScreenTakesTheMouse() throws {
        let tall = "ScrollView { VStack(spacing: 0) { Media(\"screen:child\").frame(width: 300, height: 200); Rect().frame(width: 10, height: 2000) } }.fillWidth().fillHeight()"
        let covered = "ZStack { \(list().split(separator: "\n").last ?? ""); Media(\"screen:child\").frame(width: 300, height: 240) }.fillWidth().fillHeight()"
        let button = "Rect().fillWidth().fillHeight().onTap { emit(\"child\") }"
        for (source, inner, parentTakes) in [(tall, button, true), ("state count = 60\n" + covered, button, false), (tall, list(), false)] {
            events = []
            let child = try open(inner), window = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
            window.embedded = { $0 == "screen:child" ? child : nil }
            window.frame(size, scale: 1, time: 0)
            click(window, strip)
            XCTAssertEqual(events, [inner == button ? "child" : "row 2"])
            window.exit()
            aim(window, at: strip)
            click(window, CGPoint(x: 295, y: 150))
            XCTAssertEqual(window.indicator.hovered != nil, parentTakes)
            XCTAssertEqual(events.count, parentTakes || inner != button ? 1 : 2)
            XCTAssertEqual(try scroll(in: window).scrollOffset.y, parentTakes ? 216 : 0)
            window.scroll(strip, dx: 0, dy: -40, precise: false)
            XCTAssertEqual(window.indicator.hovered != nil, parentTakes)
        }
    }

    func testAnIdleScreenAsksForNoFrames() throws {
        let images = try Images(icons: nil, media: nil), type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: images)
        let painter = Painter(type: type, images: images)
        let session = LoomLayoutSession(document: try LoomCompiler.compile(list()), measurer: type), root = session.layout(in: size)
        var found: Element?
        root.forEachDescendant { if $0.kind == .scroll { found = $0 } }
        let scroll = try XCTUnwrap(root.kind == .scroll ? root : found)
        func next(_ time: Double) -> Double? {
            painter.time = time
            return painter.paint(root, size: size, background: .clear)
        }
        XCTAssertNil(next(0))
        painter.indicator.flash(scroll, at: 5)
        XCTAssertEqual(try XCTUnwrap(next(5)), 0.9, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(next(6)), 1.0 / 60, accuracy: 0.001)
        XCTAssertNil(next(6.21))
        painter.indicator.hover(scroll, at: 7)
        XCTAssertNil(next(7))
        painter.indicator.hover(nil, at: 8)
        XCTAssertNotNil(next(8))
        XCTAssertNil(next(9.21))
    }
}
