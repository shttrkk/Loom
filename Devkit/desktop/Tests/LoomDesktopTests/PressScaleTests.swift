@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PressScaleTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100), inside = CGPoint(x: 100, y: 50), outside = CGPoint(x: 5, y: 5)
    private var drawn = CGRect.zero, alpha = 0.0

    private func open(_ modifiers: String, rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("""
        ZStack { Image("probe").frame(width: 80, height: 40)\(modifiers) }.fillWidth().fillHeight()
        """), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.draw { [weak self] _, canvas, rect in
            self?.drawn = canvas.t.bounds(rect)
            self?.alpha = canvas.alpha
            return true
        }
        scale(screen, 0)
        return screen
    }

    @discardableResult
    private func scale(_ screen: Screen, _ time: Double, file: StaticString = #filePath, line: UInt = #line) -> Double {
        screen.frame(size, scale: 1, time: time)
        XCTAssertEqual(drawn.midX, 100, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(drawn.midY, 50, accuracy: 1e-9, file: file, line: line)
        return Double(drawn.width) / 80
    }

    private func down(_ screen: Screen) { screen.down(inside, button: 0, clicks: 1, modifiers: 0) }
    private func up(_ screen: Screen, _ p: CGPoint) { screen.up(p, button: 0, clicks: 1, modifiers: 0) }

    private let spring = [(0.0, 0.0), (0.03, 0.3834), (0.05, 0.7186), (0.1, 1.0610), (0.15, 1.0272), (0.2, 0.9970), (0.3, 1), (9, 1)]

    func testAPressSpringsToTheScaleAndTheReleaseSpringsBack() throws {
        for (modifier, target) in [("0.8", 0.8), ("1.25", 1.25)] {
            for rightToLeft in [false, true] {
                let screen = try open(".pressScale(\(modifier)).onTap { emit(\"tap\") }", rightToLeft: rightToLeft)
                XCTAssertEqual(scale(screen, 1), 1)
                down(screen)
                for (time, progress) in spring { XCTAssertEqual(scale(screen, 2 + time), 1 + (target - 1) * progress, accuracy: 0.003, "\(modifier) down \(time)") }
                XCTAssertEqual(scale(screen, 20), target, accuracy: 1e-9)
                up(screen, inside)
                for (time, progress) in spring { XCTAssertEqual(scale(screen, 30 + time), target + (1 - target) * progress, accuracy: 0.003, "\(modifier) up \(time)") }
                XCTAssertEqual(scale(screen, 50), 1)
            }
        }
    }

    func testAClickBetweenTwoFramesStillSpringsBack() throws {
        let screen = try open(".pressScale(0.8).onTap { emit(\"tap\") }")
        down(screen)
        up(screen, inside)
        XCTAssertEqual(scale(screen, 1), 0.8, accuracy: 1e-9)
        XCTAssertEqual(scale(screen, 1.3), 1)
    }

    func testPressScaleTakesThePlaceOfDimming() throws {
        for (modifier, expected) in [(".pressScale(0.8)", 1), ("", 0.6), (".pressScale(1)", 0.6), (".pressScale(0.8).pressOpacity(0.2)", 1)] {
            let screen = try open("\(modifier).onTap { emit(\"tap\") }")
            XCTAssertEqual(alpha, 1)
            down(screen)
            scale(screen, 1)
            XCTAssertEqual(alpha, expected, accuracy: 1e-9, modifier)
        }
    }

    func testLeavingTheViewReleasesItAndComingBackPressesItAgain() throws {
        let screen = try open(".pressScale(0.8).onTap { emit(\"tap\") }")
        var taps = 0
        screen.emitted = { _, _ in taps += 1; return true }
        down(screen)
        scale(screen, 1)
        XCTAssertEqual(scale(screen, 2), 0.8, accuracy: 1e-9)
        screen.move(outside, held: true)
        scale(screen, 3)
        XCTAssertEqual(scale(screen, 4), 1)
        screen.move(inside, held: true)
        scale(screen, 5)
        XCTAssertEqual(scale(screen, 6), 0.8, accuracy: 1e-9)
        up(screen, inside)
        scale(screen, 7)
        XCTAssertEqual(scale(screen, 8), 1)
        XCTAssertEqual(taps, 1)
    }

    func testAShrunkViewKeepsItsHitArea() throws {
        let screen = try open(".pressScale(0.2).onTap { emit(\"tap\") }"), edge = CGPoint(x: 62, y: 32)
        var taps = 0
        screen.emitted = { _, _ in taps += 1; return true }
        screen.down(edge, button: 0, clicks: 1, modifiers: 0)
        scale(screen, 1)
        XCTAssertEqual(scale(screen, 2), 0.2, accuracy: 1e-9)
        up(screen, edge)
        XCTAssertEqual(taps, 1)
    }

    func testADisabledViewDoesNotScale() throws {
        let screen = try open(".pressScale(0.8).onLongPress { emit(\"hold\") }.disabled()")
        down(screen)
        scale(screen, 1)
        XCTAssertEqual(scale(screen, 2), 1)
    }

    func testUnusualScalesAreDrawn() throws {
        let document = try LoomCompiler.compile("""
        state scale = 1.0
        VStack { Text("Label").underline(); Image("missing").frame(width: 20, height: 20) }
            .padding(h: 10, v: 10).background(.accent).cornerRadius(8).border(.red, width: 1).shadow(4).clip()
            .pressScale(scale).onTap { emit("tap") }
        """)
        for scale in [0, -2, 1e12, 1e300, .nan, .infinity] {
            let screen = try Screen(document: document, title: "", size: size, state: ["scale": .double(scale)])
            screen.frame(size, scale: 1, time: 0)
            down(screen)
            for time in [1, 1.05, 1.1, 2] { screen.frame(size, scale: 1, time: time) }
            up(screen, inside)
            for time in [3, 3.05, 3.1, 4] { screen.frame(size, scale: 1, time: time) }
        }
    }

    private func element(_ source: String) throws -> Element {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        return try XCTUnwrap(runtime.root)
    }

    func testFramesAreRequestedOnlyWhileTheScaleMoves() throws {
        let images = try Images(icons: nil, media: nil), type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: images)
        let painter = Painter(type: type, images: images)
        let button = try element("Rect().pressScale(0.9).onTap { emit(\"tap\") }")
        func wake(_ time: Double) -> Double? {
            painter.time = time
            return painter.paint(button, size: size, background: .clear)
        }
        XCTAssertNil(wake(0))
        painter.pressed = button
        XCTAssertNotNil(wake(1))
        XCTAssertNotNil(wake(1.29))
        XCTAssertNil(wake(1.31))
        XCTAssertNil(wake(5))
        painter.pressed = nil
        XCTAssertNotNil(wake(6))
        XCTAssertNil(wake(6.31))
        XCTAssertNil(wake(7))
    }

    func testControlsWithTheirOwnMotionDoNotScale() throws {
        for source in ["Toggle(true).pressScale(0.5)", "state level = 0.5\nSlider(value: $level).pressScale(0.5)", "Segments(titles: [\"A\", \"B\"], selected: 0).pressScale(0.5)", "TextField(\"Name\").pressScale(0.5)"] {
            XCTAssertFalse(PressScale.applies(to: try element(source)), source)
        }
        XCTAssertTrue(PressScale.applies(to: try element("Button(\"Send\").pressScale(0.5)")))
        XCTAssertFalse(PressScale.applies(to: try element("Button(\"Send\").pressScale(1)")))
    }
}
