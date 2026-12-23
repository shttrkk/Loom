@testable import LoomDesktop
import LoomCompiler
import XCTest

final class HoverTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        return screen
    }

    func testWindowExitReportsTheLastLocalPointOnce() throws {
        let screen = try open("""
        Rect().frame(width: 120, height: 60).margin(leading: 30, top: 10)
            .onHover { emit("hover", hovering, x, y) }
        """)
        screen.frame(size, scale: 1, time: 0)
        screen.move(CGPoint(x: 40, y: 15), held: false)
        screen.move(CGPoint(x: 60, y: 30), held: false)
        screen.exit()
        screen.exit()
        XCTAssertEqual(events, ["hover true 10 5", "hover true 30 20", "hover false 30 20"])
    }

    func testCrossingBetweenViewsReportsThePointInEachView() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 100).onHover { emit("top", hovering, x, y) }
            Rect().frame(width: 200, height: 100).onHover { emit("bottom", hovering, x, y) }
        }
        """)
        screen.frame(size, scale: 1, time: 0)
        screen.move(CGPoint(x: 30, y: 120), held: false)
        screen.move(CGPoint(x: 40, y: 90), held: false)
        screen.exit()
        XCTAssertEqual(events, ["bottom true 30 20", "bottom false 40 -10", "top true 40 90", "top false 40 90"])
    }

    func testCrossingAnEmbeddedScreenConvertsTheLeavingPoint() throws {
        let window = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 50).onHover { emit("outer", hovering, x, y) }
            Media("screen:child").frame(width: 200, height: 150)
        }
        """)
        let child = try open("Rect().fillWidth().fillHeight().onHover { emit(\"inner\", hovering, x, y) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 10, y: 20), held: false)
        window.move(CGPoint(x: 30, y: 70), held: false)
        window.move(CGPoint(x: 40, y: 45), held: false)
        XCTAssertEqual(events, ["outer true 10 20", "outer false 30 70", "inner true 30 20", "inner false 40 -5", "outer true 40 45"])
    }

    func testScrollingOntoAnEmbeddedScreenUpdatesTheExitPoint() throws {
        let window = try open("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 200, height: 50).onHover { emit("hover", hovering, x, y) }
                Media("screen:child").frame(width: 200, height: 200)
            }
        }
        """)
        let child = try open("Rect().fillWidth().fillHeight()")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        let point = CGPoint(x: 30, y: 20)
        window.move(point, held: false)
        window.scroll(point, dx: 0, dy: -40, precise: true)
        XCTAssertEqual(events, ["hover true 30 20", "hover false 30 60"])
    }

    func testNonfiniteExitUsesTheLastLocalPoint() throws {
        let screen = try open("Rect().fillWidth().fillHeight().onHover { emit(\"hover\", hovering, x, y) }")
        screen.frame(size, scale: 1, time: 0)
        for point in [CGPoint(x: CGFloat.nan, y: 50), CGPoint(x: 50, y: CGFloat.infinity)] {
            events = []
            screen.move(CGPoint(x: 30, y: 20), held: false)
            screen.move(point, held: false)
            XCTAssertEqual(events, ["hover true 30 20", "hover false 30 20"])
        }
    }
}
