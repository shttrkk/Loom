@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class CrossfadeTests: XCTestCase {
    private final class Stage {
        let session: LoomLayoutSession, painter: Painter
        private(set) var drawn: [String: Double] = [:]
        private(set) var layers = 0

        init(_ source: String, icons: URL) throws {
            let images = try Images(icons: icons, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), state: [:], measurer: type, trust: .app)
            painter = Painter(type: type, images: images)
            painter.art = { [unowned self] name, canvas, _ in
                drawn[name, default: 0] += canvas.alpha
                layers += 1
                return true
            }
        }

        @discardableResult
        func frame(_ time: Double) -> Double? {
            let size = CGSize(width: 100, height: 100)
            (drawn, layers) = ([:], 0)
            painter.time = time
            return painter.paint(session.layout(in: size), size: size, background: .clear)
        }

        func set(_ name: String, _ value: Value) { session.runtime.set(name, value) }

        func all(_ kind: NodeKind) -> [Element] {
            var found: [Element] = []
            session.runtime.root.forEachDescendant { if $0.kind == kind { found.append($0) } }
            return found
        }
    }

    private func open(_ source: String) throws -> Stage {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for name in ["a", "b", "c"] {
            try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"20\" height=\"20\" viewBox=\"0 0 20 20\"><path d=\"M0 0H20V20H0Z\"/></svg>".utf8).write(to: folder.appendingPathComponent(name + ".svg"))
        }
        return try Stage(source, icons: folder)
    }

    private func stage(_ modifiers: String, name: String = "a") throws -> Stage {
        try open("""
        state name = "\(name)"
        state ink = "red"
        state shown = 1
        state there = true
        state away = 0
        state seconds = 0
        VStack { HStack { if there { Image(name).frame(width: 40, height: 40)\(modifiers) } }.offset(x: away, y: 0) }
        """)
    }

    private func check(_ stage: Stage, _ expected: [String: Double], line: UInt = #line) {
        XCTAssertEqual(Set(stage.drawn.keys), Set(expected.keys), line: line)
        for (name, share) in expected { XCTAssertEqual(stage.drawn[name] ?? 0, share, accuracy: 1e-6, name, line: line) }
    }

    func testAChangedNameFadesFromTheOldPictureToTheNewOne() throws {
        for (modifiers, duration) in [(".crossfade(0.4)", 0.4), (".crossfade()", 0.2)] {
            let stage = try stage(modifiers)
            XCTAssertNil(stage.frame(0))
            check(stage, ["a": 1])
            stage.set("name", .string("b"))
            XCTAssertEqual(stage.frame(10), 1.0 / 60)
            check(stage, ["a": 1])
            XCTAssertEqual(stage.frame(10 + duration / 4), 1.0 / 60)
            check(stage, ["a": 0.75, "b": 0.25])
            XCTAssertNil(stage.frame(10 + duration * 1.001))
            check(stage, ["b": 1])
        }
    }

    func testAPictureWithoutAFadeChangesAtOnce() throws {
        for modifiers in ["", ".crossfade(0)", ".crossfade(-1)", ".crossfade(false)"] {
            let stage = try stage(modifiers)
            stage.frame(0)
            stage.set("name", .string("b"))
            XCTAssertNil(stage.frame(1))
            check(stage, ["b": 1])
        }
    }

    func testAPictureAppearsAndLeavesWithTheEmptyName() throws {
        let stage = try stage(".crossfade(1)", name: "")
        XCTAssertNil(stage.frame(0))
        check(stage, [:])
        stage.set("name", .string("a"))
        XCTAssertNotNil(stage.frame(1))
        XCTAssertNotNil(stage.frame(1.5))
        check(stage, ["a": LoomTimingCurve(.named("easeOut")).value(at: 0.5)])
        XCTAssertNil(stage.frame(2))
        check(stage, ["a": 1])
        stage.set("name", .string(""))
        XCTAssertNotNil(stage.frame(3))
        XCTAssertNotNil(stage.frame(3.75))
        check(stage, ["a": 0.25])
        XCTAssertNil(stage.frame(4))
        check(stage, [:])
    }

    func testThePlaceholderOfAnUnknownPictureFadesToo() throws {
        let stage = try stage(".crossfade(1)")
        stage.frame(0)
        stage.set("name", .string("unknown"))
        XCTAssertNotNil(stage.frame(1))
        stage.frame(1.25)
        check(stage, ["a": 0.75, "unknown": 0.25])
    }

    func testTheOldPictureKeepsItsColor() throws {
        let stage = try stage(".color(ink).crossfade(1)"), red = Ink(1, 0, 0), green = Ink(0, 1, 0)
        func colors() throws -> [Ink] {
            try XCTUnwrap(stage.painter.look(try XCTUnwrap(stage.all(.image).first)).fade).layers(at: stage.painter.time).map(\.picture.color)
        }
        stage.set("ink", .string("#ff0000"))
        stage.frame(0)
        XCTAssertEqual(try colors(), [red])
        stage.set("ink", .string("#00ff00"))
        XCTAssertNil(stage.frame(1))
        XCTAssertEqual(try colors(), [green])
        stage.set("ink", .string("#ff0000"))
        stage.set("name", .string("b"))
        XCTAssertNotNil(stage.frame(2))
        XCTAssertEqual(try colors(), [green, red])
    }

    func testATintAndAPressedPictureFadeToo() throws {
        let tinted = try stage(".tint(ink).crossfade(1)")
        tinted.frame(0)
        tinted.set("ink", .string("green"))
        XCTAssertNotNil(tinted.frame(1))
        tinted.frame(1.25)
        XCTAssertEqual(tinted.layers, 2)
        check(tinted, ["a": 1.25])
        let pressed = try stage(".pressImage(\"b\").pressOpacity(1).crossfade(1)")
        pressed.frame(0)
        pressed.painter.pressed = pressed.all(.image).first
        XCTAssertNotNil(pressed.frame(1))
        pressed.frame(1.5)
        check(pressed, ["a": 0.5, "b": 0.5])
    }

    func testAChangeDuringAFadeStartsFromWhatIsShown() throws {
        let stage = try stage(".crossfade(1)")
        stage.frame(0)
        stage.set("name", .string("b"))
        stage.frame(1)
        stage.set("name", .string("c"))
        stage.frame(1.5)
        check(stage, ["a": 0.5, "b": 0.5])
        stage.frame(2)
        check(stage, ["a": 0.25, "b": 0.25, "c": 0.5])
        XCTAssertNil(stage.frame(2.5))
        check(stage, ["c": 1])
    }

    func testFastChangesAndLongFadesStayBounded() throws {
        let stage = try stage(".crossfade(1000000)")
        stage.frame(0)
        for step in 1...200 {
            stage.set("name", .string(["a", "b", "c"][step % 3]))
            stage.frame(Double(step) / 10)
            XCTAssertLessThanOrEqual(stage.layers, 5)
        }
        XCTAssertNil(stage.frame(621))
        check(stage, ["c": 1])
        stage.set("name", .string("a"))
        stage.frame(700)
        XCTAssertNil(stage.frame(1))
    }

    func testOnlyAPictureThatWasOnScreenFades() throws {
        let stage = try stage(".opacity(shown).crossfade(1)")
        stage.frame(0)
        stage.set("shown", .int(0))
        stage.frame(1)
        stage.set("name", .string("b"))
        stage.frame(2)
        stage.set("shown", .int(1))
        XCTAssertNil(stage.frame(3))
        check(stage, ["b": 1])
        stage.set("there", .bool(false))
        XCTAssertNil(stage.frame(4))
        stage.set("name", .string("c"))
        stage.set("there", .bool(true))
        XCTAssertNil(stage.frame(5))
        check(stage, ["c": 1])
    }

    func testAFadeThatStartsWithTheChangeKnowsTheOldPicture() throws {
        let stage = try stage(".crossfade(seconds)")
        stage.frame(0)
        stage.set("name", .string("b"))
        stage.set("seconds", .int(1))
        XCTAssertNotNil(stage.frame(1))
        stage.frame(1.5)
        check(stage, ["a": 0.5, "b": 0.5])
        stage.set("seconds", .int(0))
        stage.set("name", .string("c"))
        XCTAssertNil(stage.frame(1.75))
        check(stage, ["c": 1])
    }

    func testAReusedListRowDoesNotFadeFromItsOldPicture() throws {
        let stage = try open("""
        ScrollView { List(spacing: 0) { for i in range(1000) key i { Image(i < 100 ? "a" : "b").frame(width: 40, height: 40).crossfade(1) } } }.fillWidth().fillHeight()
        """)
        stage.frame(0)
        XCTAssertEqual(Set(stage.drawn.keys), ["a"])
        let before = Set(stage.all(.image).map { ObjectIdentifier($0) })
        try XCTUnwrap(stage.all(.scroll).first).scrollOffset = CGPoint(x: 0, y: 20000)
        XCTAssertNil(stage.frame(1))
        XCTAssertFalse(before.isDisjoint(with: stage.all(.image).map { ObjectIdentifier($0) }))
        XCTAssertGreaterThan(stage.layers, 0)
        check(stage, ["b": Double(stage.layers)])
    }

    func testAPictureOutsideTheWindowKeepsTheScreenIdle() throws {
        let stage = try stage(".crossfade(1)")
        stage.frame(0)
        stage.set("name", .string("b"))
        XCTAssertNotNil(stage.frame(1))
        stage.set("away", .int(-80))
        XCTAssertNil(stage.frame(1.1))
        stage.set("away", .int(0))
        XCTAssertNil(stage.frame(1.2))
        check(stage, ["b": 1])
        let clipped = try open("""
        state name = "a"
        VStack { HStack { Image(name).frame(width: 40, height: 40).crossfade(1).offset(x: -50, y: 0) }.cornerRadius(8).clip() }
        """)
        clipped.frame(0)
        clipped.set("name", .string("b"))
        XCTAssertNil(clipped.frame(1))
        stage.set("away", .int(900))
        XCTAssertNil(stage.frame(1.25))
        check(stage, [:])
        stage.set("name", .string("c"))
        XCTAssertNil(stage.frame(2))
        stage.set("away", .int(0))
        XCTAssertNil(stage.frame(2.5))
        check(stage, ["c": 1])
    }

    func testAHostPictureFadesOverTheOldOneOnceItIsLoaded() throws {
        func shares(_ modifiers: String, _ steps: [(name: String, state: Crossfade.State, time: Double)]) throws -> [String: Double] {
            let stage = try stage(modifiers), hosted: [String: UInt32] = ["photo:1": 1, "photo:2": 2, "photo:same": 1]
            stage.frame(0)
            let element = try XCTUnwrap(stage.all(.image).first)
            func picture(_ name: String) -> Crossfade.Picture { .init(name, tint: nil, color: .clear) }
            var fade = Crossfade(picture(steps[0].name), of: element, in: 0)
            for (frame, step) in steps.enumerated() {
                fade = fade.next(picture(step.name), of: element, in: frame, at: step.time, host: { hosted[$0] }) { _ in step.state }
                if !fade.runs(at: step.time), fade.picture.name == step.name { fade.drawn = step.state == .ready }
            }
            return Dictionary(uniqueKeysWithValues: fade.layers(at: steps[steps.count - 1].time).map { ($0.picture.name, $0.share) })
        }
        let hosted = ".crossfade(1, hosted: true)"
        XCTAssertEqual(try shares(hosted, [("photo:1", .ready, 0), ("photo:2", .loading, 1), ("photo:2", .loading, 5)]), ["photo:1": 1])
        XCTAssertEqual(try shares(hosted, [("photo:1", .ready, 0), ("photo:2", .loading, 1), ("photo:2", .ready, 5), ("photo:2", .ready, 5.25)]), ["photo:1": 1, "photo:2": 0.25])
        XCTAssertEqual(try shares(hosted, [("photo:1", .ready, 0), ("photo:2", .loading, 1), ("photo:2", .missing, 5)]), ["photo:2": 1])
        XCTAssertEqual(try shares(hosted, [("photo:1", .loading, 0), ("photo:2", .loading, 1)]), ["photo:2": 1])
        XCTAssertEqual(try shares(hosted, [("photo:1", .ready, 0), ("photo:same", .ready, 1)]), ["photo:same": 1])
        XCTAssertEqual(try shares(hosted, [("a", .ready, 0), ("photo:1", .ready, 1)]), ["photo:1": 1])
        XCTAssertEqual(try shares(hosted, [("photo:1", .ready, 0), ("a", .ready, 1)]), ["a": 1])
        XCTAssertEqual(try shares(".crossfade(1)", [("photo:1", .ready, 0), ("photo:2", .loading, 1)]), ["photo:2": 1])
        XCTAssertEqual(try shares(".crossfade(1)", [("a", .loading, 0), ("b", .loading, 1)]), ["b": 1])
        XCTAssertEqual(try shares(".crossfade(1)", [("a", .ready, 0), ("b", .loading, 1)]), ["a": 1])
    }
}
