@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ScrubTests: XCTestCase {
    private let size = CGSize(width: 216, height: 100)
    private var events: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { name, args in
            self.events.append(((name == "scrub" ? [] : [name]) + args.map { $0 == .null ? "nil" : $0.text }).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func open(slider: String, _ modifiers: String = "") throws -> Screen {
        try open("""
        state position = 0.25
        state locked = false
        state gone = false
        VStack(spacing: 0) {
            if !gone {
                Slider(position, min: 0, max: 1, \(slider)).frame(width: 216, height: 40)\(modifiers).disabled(locked)
                    .onScrub { emit("scrub", phase, value) }
                    .onChange { emit("seek", newValue) }
            }
            Rect().frame(width: 216, height: 60)
        }
        """)
    }

    private func press(_ screen: Screen, _ x: Double) { screen.down(CGPoint(x: x, y: 20), button: 0, clicks: 1, modifiers: 0) }
    private func move(_ screen: Screen, _ x: Double, y: Double = 20, held: Bool = true) { screen.move(CGPoint(x: x, y: y), held: held) }
    private func release(_ screen: Screen, _ x: Double, y: Double = 20) { screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0) }

    private func reported() -> [String] {
        defer { events = [] }
        return events
    }

    func testASeekBarFollowsTheDragAndSeeksOnRelease() throws {
        let screen = try open(slider: "lineWidth: 5", ".linear([\"live\": false])")
        move(screen, 58, held: false)
        move(screen, 58, held: false)
        XCTAssertEqual(reported(), ["hover 0.25"])
        press(screen, 108)
        XCTAssertEqual(reported(), ["hover 0.5", "start nil", "move nil"])
        move(screen, 158)
        move(screen, 400)
        XCTAssertEqual(reported(), ["hover 0.75", "move 0.75", "hover 1", "move 1"])
        move(screen, 158)
        release(screen, 158)
        XCTAssertEqual(reported(), ["hover 0.75", "move 0.75", "end nil", "seek 0.75", "move nil"])
        move(screen, 158, y: 80, held: false)
        XCTAssertEqual(reported(), ["hover nil"])
    }

    func testABarChangesWithTheDragAndOnceMoreAfterTheEnd() throws {
        let screen = try open(slider: "lineWidth: 5")
        press(screen, 108)
        release(screen, 108)
        XCTAssertEqual(reported(), ["hover 0.5", "start nil", "end nil", "seek 0.5"])
        press(screen, 108)
        move(screen, 158)
        release(screen, 158)
        XCTAssertEqual(reported(), ["start nil", "hover 0.75", "seek 0.75", "end nil", "seek 0.75"])
    }

    func testASliderWithAKnobEndsAfterItsLastChange() throws {
        let screen = try open(slider: "knob: 16")
        press(screen, 108)
        XCTAssertEqual(reported(), ["hover 0.5", "start nil", "seek 0.5"])
        release(screen, 158)
        XCTAssertEqual(reported(), ["seek 0.75", "end nil"])
        press(screen, 108)
        _ = reported()
        release(screen, 58)
        XCTAssertEqual(reported(), ["seek 0.25", "end nil"])
    }

    func testABarSeeksBetweenItsSteps() throws {
        let screen = try open(slider: "step: 0.25, lineWidth: 5")
        press(screen, 108)
        move(screen, 133)
        release(screen, 133)
        XCTAssertEqual(reported().filter { $0.hasPrefix("seek") }, ["seek 0.625", "seek 0.625"])
    }

    func testAnotherButtonDoesNotEndTheDrag() throws {
        let screen = try open(slider: "lineWidth: 5", ".linear([\"live\": false])")
        press(screen, 108)
        move(screen, 158)
        _ = reported()
        for button: UInt32 in 1...2 {
            screen.down(CGPoint(x: 158, y: 20), button: button, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: 158, y: 20), button: button, clicks: 1, modifiers: 0)
        }
        XCTAssertEqual(reported(), [])
        release(screen, 158)
        XCTAssertEqual(reported(), ["end nil", "seek 0.75", "move nil"])
    }

    func testAHoverEndsOnTheRowWhereItBegan() throws {
        let screen = try open("""
        state items = map(range(0, 200), i => ["id": i])
        ScrollView { List(spacing: 0) { for item in items key item.id {
            Slider(0.5, min: 0, max: 1, lineWidth: 5).frame(width: 216, height: 50).onScrub { emit("scrub", item.id, phase, value) }
        } } }
        """)
        move(screen, 108, held: false)
        XCTAssertEqual(reported(), ["0 hover 0.5"])
        screen.show(["items": .list((100..<200).map { .record(["id": .int($0)]) })])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(reported(), ["0 hover nil", "100 hover 0.5"])
    }

    func testABarThatIsDisabledOrGoneAtTheReleaseOnlyEnds() throws {
        for change in ["locked", "gone"] {
            let screen = try open(slider: "lineWidth: 5", ".linear([\"live\": false])")
            press(screen, 108)
            _ = reported()
            screen.show([change: .bool(true)])
            screen.frame(size, scale: 1, time: 0)
            screen.frame(size, scale: 1, time: 0)
            move(screen, 158)
            release(screen, 158)
            XCTAssertEqual(reported(), ["end nil"], change)
        }
    }

    func testABarThatLostItsReleaseEndsAtTheNextPress() throws {
        let screen = try open(slider: "lineWidth: 5", ".linear([\"live\": false])")
        press(screen, 108)
        move(screen, 158)
        _ = reported()
        screen.exit()
        XCTAssertEqual(reported(), ["hover nil"])
        move(screen, 20, y: 80, held: false)
        XCTAssertEqual(reported(), [])
        screen.down(CGPoint(x: 20, y: 80), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(reported(), ["end nil", "seek 0.75", "move nil"])
    }

    func testAReleaseOutsideTheBarStopsTheHover() throws {
        let screen = try open(slider: "lineWidth: 5")
        press(screen, 108)
        move(screen, 158, y: 90)
        _ = reported()
        release(screen, 158, y: 90)
        XCTAssertEqual(reported(), ["end nil", "seek 0.75", "hover nil"])
        screen.down(CGPoint(x: 20, y: 80), button: 0, clicks: 1, modifiers: 0)
        move(screen, 20)
        XCTAssertEqual(reported(), [])
    }

    func testPreviewsCanUseTheWholeControl() throws {
        let screen = try open(slider: "lineWidth: 5", ".padding(leading: 100).linear([\"live\": false, \"scrubUsesControlWidth\": true])")
        press(screen, 54)
        move(screen, 162)
        release(screen, 162)
        XCTAssertEqual(reported(), ["hover 0.25", "start nil", "move nil", "hover 0.75", "move 0.75", "end nil", "seek 0.54", "move nil"])
    }

    func testAPlainSliderStillFollowsThePress() throws {
        let screen = try open(slider: "step: 0.25")
        press(screen, 104)
        move(screen, 156)
        release(screen, 156)
        XCTAssertEqual(reported().filter { !$0.hasPrefix("hover") }, ["seek 0.5", "seek 0.75"])
    }

    func testOnlyAWaitingBarShowsTheDraggedPosition() throws {
        let images = try Images(icons: nil, media: nil), type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: images)
        for (live, shown) in [(false, 0.75), (true, 0.25)] {
            let session = LoomLayoutSession(document: try LoomCompiler.compile("""
            VStack { Slider(0.25, min: 0, max: 1, lineWidth: 5).linear(["live": \(live)]).frame(width: 216, height: 40).onChange { emit("seek") }.id("bar") }
            """), measurer: type)
            var found: Element?
            session.layout(in: size).forEachDescendant { if $0.style.id == "bar" { found = $0 } }
            let bar = try XCTUnwrap(found), painter = Painter(type: type, images: images), scrubbing = painter.scrubbing
            XCTAssertFalse(scrubbing.track(bar, to: CGPoint(x: 108, y: 20), began: true, in: session.runtime))
            XCTAssertEqual(scrubbing.track(bar, to: CGPoint(x: 158, y: 20), began: false, in: session.runtime), live)
            XCTAssertEqual(painter.sliderFraction(bar), shown)
            scrubbing.release(bar, cancelled: false, in: session.runtime) {}
            XCTAssertEqual(painter.sliderFraction(bar), 0.25)
        }
    }
}
