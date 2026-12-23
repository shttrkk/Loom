@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class PressLookTests: XCTestCase {
    private static var captured: (screen: Screen, size: CGSize, time: Double)?
    private let size = CGSize(width: 200, height: 100), inside = CGPoint(x: 80, y: 50), outside = CGPoint(x: 5, y: 5)
    private var shown: [CGRect] = [], image = "", alpha = 0.0
    private var events: [String] = []

    private func open(_ source: String, rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.clock.uptime = { 0 }
        screen.draw { [unowned self] name, canvas, rect in
            image = name
            alpha = canvas.alpha
            shown.append(canvas.t.bounds(rect))
            return true
        }
        screen.emitted = { [unowned self] name, args in
            events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        events = []
        paint(screen, 0)
        return screen
    }

    private func view(_ modifiers: String) -> String {
        "ZStack { Image(\"idle\").frame(width: 80, height: 40).pressImage(\"down\")\(modifiers) }.fillWidth().fillHeight()"
    }

    private func paint(_ screen: Screen, _ time: Double) {
        shown = []
        screen.frame(size, scale: 1, time: time)
    }

    private func look(_ screen: Screen, _ time: Double) -> String {
        paint(screen, time)
        return "\(image) \((alpha * 100).rounded() / 100)"
    }

    private func down(_ screen: Screen, _ p: CGPoint? = nil) { screen.down(p ?? inside, button: 0, clicks: 1, modifiers: 0) }
    private func up(_ screen: Screen, _ p: CGPoint? = nil) { screen.up(p ?? inside, button: 0, clicks: 1, modifiers: 0) }

    func testThePressedLookFollowsThePointer() throws {
        let screen = try open(view(".onTap { emit(\"tap\") }"))
        XCTAssertEqual(look(screen, 0), "idle 1.0")
        down(screen)
        XCTAssertEqual(look(screen, 1), "down 0.6")
        screen.move(outside, held: true)
        XCTAssertEqual(look(screen, 2), "idle 1.0")
        screen.move(inside, held: true)
        XCTAssertEqual(look(screen, 3), "down 0.6")
        screen.exit()
        XCTAssertEqual(look(screen, 4), "idle 1.0")
        screen.move(inside, held: true)
        XCTAssertEqual(look(screen, 5), "down 0.6")
        up(screen)
        XCTAssertEqual(look(screen, 6), "idle 1.0")
        XCTAssertEqual(events, ["tap"])
    }

    func testALongPressLooksPressedUntilTheRelease() throws {
        let screen = try open(view(".onTap { emit(\"tap\") }.onLongPress { emit(\"hold\") }"))
        down(screen)
        paint(screen, 1)
        XCTAssertEqual(events, ["hold"])
        XCTAssertEqual(look(screen, 2), "down 0.6")
        up(screen)
        XCTAssertEqual(look(screen, 3), "idle 1.0")
        XCTAssertEqual(events, ["hold"])
    }

    func testALostReleaseEndsThePress() throws {
        let screen = try open(view(".onPress { emit(\"press\", pressed) }.onTap { emit(\"tap\") }.onLongPress { emit(\"hold\") }"))
        down(screen)
        XCTAssertEqual(look(screen, 0.1), "down 0.6")
        screen.move(inside, held: false)
        XCTAssertEqual(look(screen, 1), "idle 1.0")
        XCTAssertEqual(events, ["press true", "press false"])
        up(screen)
        XCTAssertEqual(events, ["press true", "press false"])
        down(screen)
        up(screen)
        XCTAssertEqual(events.suffix(3), ["press true", "press false", "tap"])
    }

    func testAPressColorOrAHoverColorReplacesDimming() throws {
        for (modifier, expected) in [("", "down 0.6"), (".pressOpacity(0.2)", "down 0.2"), (".pressColor(.highlight)", "down 1.0"), (".hoverColor(.highlight)", "down 1.0")] {
            let screen = try open(view("\(modifier).onTap { emit(\"tap\") }"))
            down(screen)
            XCTAssertEqual(look(screen, 1), expected, modifier)
        }
    }

    func testALinkOrASelectionLeavesTheRowAroundItAlone() throws {
        for (text, expected) in [("Text(\"Plain text\")", 0.6), ("Text(\"[Terms and more](terms)\").markdown().onLink { emit(\"link\") }", 1), ("Text(\"Readable text\").selectable()", 1)] {
            let screen = try open("""
            HStack(spacing: 0) { Image("idle").frame(width: 80, height: 40); \(text).frame(width: 120, height: 40) }.onTap { emit("tap") }
            """)
            let row = try XCTUnwrap(shown.first)
            down(screen, CGPoint(x: row.maxX + 12, y: row.midY))
            paint(screen, 1)
            XCTAssertEqual(alpha, expected, accuracy: 1e-6, text)
        }
    }

    private func picture(_ screen: Screen, _ time: Double) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        Self.captured = (screen, size, time)
        defer {
            Self.captured = nil
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 1, { _, _, scale, _ in
            guard let (screen, size, time) = PressLookTests.captured else { return }
            screen.frame(size, scale: Double(scale), time: time)
        }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try Data(contentsOf: file)
    }

    func testControlsKeepTheirOwnLookWhilePressed() throws {
        let state = """
        state on = false
        state tab = 0
        state level = 0.5
        state text = ""
        state days = [1704067200.0, 1704153600.0, 1704240000.0]
        state series = [["id": "y0", "name": "Joined", "color": "#34C759", "values": [10.0, 20.0, 30.0]]]
        state range = [0.0, 1.0]
        state visible = ["y0"]

        """
        let controls = ["Toggle(isOn: $on)", "Segments(titles: [\"Day\", \"Night\"], binding: $tab).frame(width: 160, height: 32)", "Slider(value: $level, min: 0, max: 1).frame(width: 160, height: 24)",
                        "StepSlider(value: tab, steps: 3).frame(width: 160, height: 40).onChange { tab = newValue }", "TextField(\"Name\", text: $text).frame(width: 160, height: 32)",
                        "Chart(type: .line, series: series, x: days, range: $range, visible: $visible).frame(width: 200, height: 100)",
                        "ChartPreview(type: .line, series: series, x: days, range: $range, visible: $visible).frame(width: 200, height: 48)", "ChartLegend(series: series, visible: $visible).fillWidth()"]
        for control in controls + ["Rect().frame(width: 80, height: 40).background(.accent).onTap { emit(\"tap\") }"] {
            let screen = try open(state + "ZStack { \(control) }.fillWidth().fillHeight()"), center = CGPoint(x: 100, y: 50)
            down(screen, center)
            up(screen, center)
            paint(screen, 3)
            let idle = try picture(screen, 3)
            down(screen, center)
            let pressed = try picture(screen, 3)
            if control.hasPrefix("Rect") { XCTAssertNotEqual(pressed, idle) } else { XCTAssertEqual(pressed, idle, control) }
        }
    }

    func testThePressScaleKeepsTheAnchorInPlace() throws {
        for (anchor, rightToLeft, x, y) in [(".leading", false, 60.0, 50.0), (".leading", true, 140, 50), (".topTrailing", false, 140, 30), (".bottom", false, 100, 70), (".center", false, 100, 50)] {
            let screen = try open(view(".anchor(\(anchor)).pressScale(0.5).onTap { emit(\"tap\") }"), rightToLeft: rightToLeft), idle = try XCTUnwrap(shown.first)
            down(screen)
            paint(screen, 1)
            let pressed = try XCTUnwrap(shown.first)
            XCTAssertEqual(Double(pressed.width), 40, accuracy: 1e-6)
            let share = CGPoint(x: (x - Double(idle.minX)) / Double(idle.width), y: (y - Double(idle.minY)) / Double(idle.height))
            XCTAssertEqual(Double(pressed.minX + pressed.width * share.x), x, accuracy: 1e-6, anchor)
            XCTAssertEqual(Double(pressed.minY + pressed.height * share.y), y, accuracy: 1e-6, anchor)
        }
    }

    func testAReusedRowDoesNotInheritThePressScale() throws {
        let screen = try open("""
        ScrollView { List(spacing: 0) { for row in range(1000) key row { Image("row").frame(width: 80, height: 20).pressScale(0.5).onTap { emit("tap") } } } }
        """), p = CGPoint(x: 40, y: 50)
        down(screen, p)
        paint(screen, 1)
        XCTAssertEqual(shown.filter { abs($0.width - 40) < 0.001 }.count, 1)
        up(screen, p)
        for step in 1...5 {
            screen.scroll(p, dx: 0, dy: -3000, precise: true)
            paint(screen, 1 + Double(step) * 0.01)
            XCTAssertFalse(shown.isEmpty)
            XCTAssertEqual(shown.filter { $0.width != 80 }, [])
        }
    }
}
