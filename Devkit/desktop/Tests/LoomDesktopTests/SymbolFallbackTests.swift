@testable import LoomDesktop
import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class SymbolFallbackTests: XCTestCase {
    private let lockSVG = """
    <svg width="24" height="24" viewBox="0 0 24 24">
        <rect x="3" y="9" width="11" height="12" fill="#00ff00"/>
        <rect x="5" y="3" width="7" height="6" fill="#00ff00"/>
    </svg>
    """

    private let dotSVG = """
    <svg width="24" height="24" viewBox="0 0 24 24">
        <rect x="9" y="9" width="6" height="6" fill="#00ff00"/>
    </svg>
    """

    private func withIcons(_ files: [String: String], _ body: (URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let icons = root.appendingPathComponent("custom-icons", isDirectory: true)
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, text) in files {
            try Data(text.utf8).write(to: icons.appendingPathComponent(name))
        }
        try body(root, icons)
    }

    private func shot(_ root: URL, _ icons: URL, _ source: String, size: String = "24x24", mock: String? = nil, extra: [String] = []) throws -> Data {
        let page = root.appendingPathComponent(UUID().uuidString + ".loom")
        let out = root.appendingPathComponent(UUID().uuidString + ".png")
        try ("meta background = \"#ffffff\"\n" + source).write(to: page, atomically: true, encoding: .utf8)
        var args = [page.path, "--icons", icons.path, "--size", size, "--scale", "1", "--shot", out.path] + extra
        if let mock {
            let file = root.appendingPathComponent(UUID().uuidString + ".mock.json")
            try mock.write(to: file, atomically: true, encoding: .utf8)
            args += ["--mock", file.path]
        }
        let options = try Options(args)
        let screen = try Screen(options)
        XCTAssertTrue(try Desktop.run(screen, options))
        return try Data(contentsOf: out)
    }

    func testMissingSymbolDrawsTintedFallbackAndHonorsTintPrecedence() throws {
        try withIcons(["optionLock.svg": lockSVG]) { root, icons in
            let blank = try shot(root, icons, "Rect().frame(width: 24, height: 24)")
            let expectedRed = try shot(root, icons, #"Image("icon.optionLock").tint(.red).frame(width: 24, height: 24)"#)
            let expectedBlue = try shot(root, icons, #"Image("icon.optionLock").tint(.blue).frame(width: 24, height: 24)"#)
            let expectedAccent = try shot(root, icons, #"Image("icon.optionLock").tint(.accent).frame(width: 24, height: 24)"#)
            let plainGreen = try shot(root, icons, #"Image("icon.optionLock").color(.red).frame(width: 24, height: 24)"#)

            let fallbackRed = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).frame(width: 24, height: 24)"#)
            XCTAssertEqual(fallbackRed, expectedRed)
            XCTAssertNotEqual(fallbackRed, plainGreen)
            XCTAssertNotEqual(fallbackRed, blank)

            let inheritedRed = try shot(root, icons, #"VStack { Image("no.such.symbol").symbol(fallback: "icon.optionLock").frame(width: 24, height: 24) }.color(.red)"#)
            XCTAssertEqual(inheritedRed, expectedRed)

            let defaultAccent = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").frame(width: 24, height: 24)"#)
            XCTAssertEqual(defaultAccent, expectedAccent)
            XCTAssertNotEqual(defaultAccent, plainGreen)

            let tintOverride = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).tint(.blue).frame(width: 24, height: 24)"#)
            XCTAssertEqual(tintOverride, expectedBlue)
            XCTAssertNotEqual(tintOverride, expectedRed)

            let hoverSource = #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).hoverTint(.blue).frame(width: 24, height: 24).onTap { emit("tap") }"#
            XCTAssertEqual(try shot(root, icons, hoverSource), expectedRed)
            XCTAssertEqual(try shot(root, icons, hoverSource, extra: ["--hover", "12,12"]), expectedBlue)

            let disabledBusy = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).disabled(true).busy(true).frame(width: 24, height: 24)"#)
            XCTAssertEqual(disabledBusy, expectedRed)
            let hidden = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).hidden(true).frame(width: 24, height: 24)"#)
            XCTAssertEqual(hidden, blank)
        }

        let manifest = #"{"icon.optionLock": {"file": "optionLock.svg", "tint": "green"}}"#
        try withIcons(["optionLock.svg": lockSVG, "icons.json": manifest]) { root, icons in
            let expectedRed = try shot(root, icons, #"Image("icon.optionLock").tint(.red).frame(width: 24, height: 24)"#)
            let expectedBlue = try shot(root, icons, #"Image("icon.optionLock").tint(.blue).frame(width: 24, height: 24)"#)
            let expectedGreen = try shot(root, icons, #"Image("icon.optionLock").tint(.green).frame(width: 24, height: 24)"#)
            let direct = try shot(root, icons, #"Image("icon.optionLock").color(.red).frame(width: 24, height: 24)"#)
            let fallbackRed = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).frame(width: 24, height: 24)"#)
            let fallbackBlue = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).tint(.blue).frame(width: 24, height: 24)"#)
            XCTAssertEqual(direct, expectedGreen)
            XCTAssertEqual(fallbackRed, expectedRed)
            XCTAssertEqual(fallbackBlue, expectedBlue)
        }
    }

    func testUnavailableSymbolWithoutFallbackDrawsNothing() throws {
        try withIcons(["optionLock.svg": lockSVG]) { root, icons in
            let blank = try shot(root, icons, "Rect().frame(width: 24, height: 24)")
            let plainMissing = try shot(root, icons, #"Image("no.such.symbol").frame(width: 24, height: 24)"#)
            XCTAssertNotEqual(plainMissing, blank)

            for source in [
                #"Image("no.such.symbol").symbol(size: 18).color(.red).frame(width: 24, height: 24)"#,
                #"Image("no.such.symbol").symbol(weight: .semibold).color(.red).frame(width: 24, height: 24)"#,
                #"Image("no.such.symbol").symbol(fallback: "").color(.red).frame(width: 24, height: 24)"#,
                "state alt = nil\n" + #"Image("no.such.symbol").symbol(fallback: alt).color(.red).frame(width: 24, height: 24)"#,
                #"Image("").symbol(fallback: "icon.optionLock").color(.red).frame(width: 24, height: 24)"#,
            ] {
                XCTAssertEqual(try shot(root, icons, source), blank, source)
            }

            let missingFallback = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "no.such.fallback").frame(width: 24, height: 24)"#)
            XCTAssertEqual(missingFallback, plainMissing)
        }
    }

    func testAvailableSymbolDrawsItselfAndDirectThemeImageKeepsItsColors() throws {
        try withIcons(["lock.fill.svg": dotSVG, "optionLock.svg": lockSVG]) { root, icons in
            let expectedDotRed = try shot(root, icons, #"Image("lock.fill").tint(.red).frame(width: 24, height: 24)"#)
            let expectedDotBlue = try shot(root, icons, #"Image("lock.fill").tint(.blue).frame(width: 24, height: 24)"#)
            let fallbackRed = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).frame(width: 24, height: 24)"#)
            let available = try shot(root, icons, #"Image("lock.fill").symbol(size: 18, fallback: "icon.optionLock").color(.red).frame(width: 24, height: 24)"#)
            let availableTinted = try shot(root, icons, #"Image("lock.fill").symbol(fallback: "icon.optionLock").color(.red).tint(.blue).frame(width: 24, height: 24)"#)
            XCTAssertEqual(available, expectedDotRed)
            XCTAssertNotEqual(available, fallbackRed)
            XCTAssertEqual(availableTinted, expectedDotBlue)

            let directPlain = try shot(root, icons, #"Image("icon.optionLock").frame(width: 24, height: 24)"#)
            let switchSource = """
            state name = "icon.optionLock"
            Image(name).symbol(fallback: "icon.optionLock").color(.red).frame(width: 24, height: 24).onTap { name = "no.such.symbol" }
            """
            XCTAssertEqual(try shot(root, icons, switchSource), directPlain)
            XCTAssertEqual(try shot(root, icons, switchSource, extra: ["--click", "12,12"]), fallbackRed)
        }
    }

    func testFallbackMeasuresItsAssetAndWaitsForAsyncBitmapWithoutExtraFrames() throws {
        let wideLock = #"<svg width="30" height="18" viewBox="0 0 30 18"><rect width="30" height="18" fill="#00ff00"/></svg>"#
        try withIcons(["optionLock.svg": wideLock]) { root, icons in
            let page = root.appendingPathComponent("measure.loom")
            try """
            state size = 18.0
            state fallbackBox = nil
            state missingBox = nil
            state plainBox = nil
            VStack {
                Image("no.such.symbol").symbol(size: size, fallback: "icon.optionLock").geometry($fallbackBox)
                Image("no.such.symbol").symbol(size: size).geometry($missingBox)
                Image("no.such.symbol").geometry($plainBox)
            }.fillWidth().fillHeight().onTap { emit("boxes", fallbackBox.width, fallbackBox.height, missingBox.width, missingBox.height, plainBox.width, plainBox.height) }
            """.write(to: page, atomically: true, encoding: .utf8)
            let options = try Options([page.path, "--icons", icons.path, "--size", "120x120"])
            for value in [18.0, -5.0, 1e300, .nan, .infinity] {
                let screen = try Screen(options, state: ["size": .double(value)])
                var reported: [String] = []
                screen.emitted = { _, args in reported = args.map(\.text); return true }
                screen.frame(CGSize(width: 120, height: 120), scale: 1, time: 0)
                let point = CGPoint(x: 10, y: 10)
                screen.down(point, button: 0, clicks: 1, modifiers: 0)
                screen.up(point, button: 0, clicks: 1, modifiers: 0)
                guard reported.count == 6 else {
                    XCTFail("expected 6 box values for \(value), got \(reported)")
                    continue
                }
                XCTAssertEqual(Array(reported[0..<2]), ["30", "18"], "\(value)")
                XCTAssertEqual(Array(reported[2..<4]), Array(reported[4..<6]), "\(value)")
            }

            let images = try Images(icons: icons, media: nil)
            let type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            let painter = Painter(type: type, images: images)
            for source in [
                #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).frame(width: 24, height: 24)"#,
                #"Image("no.such.symbol").symbol(size: 18).color(.red).frame(width: 24, height: 24)"#,
            ] {
                let session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
                XCTAssertNil(painter.paint(session.layout(in: CGSize(width: 24, height: 24)), size: CGSize(width: 24, height: 24), background: .clear), source)
            }
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("async.loom"), media = folder.appendingPathComponent("media.json")
        try """
        state box = ["width": 0]
        VStack {
            Image("no.such.symbol").symbol(fallback: "photo:lock").geometry($box)
            if box.width > 40 { Text("ready").onAppear { emit("ready", box.width, box.height) } }
        }
        """.write(to: page, atomically: true, encoding: .utf8)
        try #"{"photo:lock": "lock.png"}"#.write(to: media, atomically: true, encoding: .utf8)
        let screen = try Screen(Options([page.path, "--media", media.path]))
        var state: UInt32 = 0, events: [String] = []
        screen.images.probe = { _ in (state, CGSize(width: 80, height: 60)) }
        screen.emitted = { events += $1.map(\.text); return true }
        screen.frame(CGSize(width: 200, height: 100), scale: 1, time: 0)
        XCTAssertEqual(events, [])
        state = 1
        screen.frame(CGSize(width: 200, height: 100), scale: 1, time: 1)
        XCTAssertEqual(events, ["80", "60"])
    }

    func testFallbackWorksRightToLeftInNestedScreensAndLazyLists() throws {
        try withIcons(["optionLock.svg": lockSVG, "directLock.svg": dotSVG]) { root, icons in
            let rtlMock = #"{"direction": "rtl"}"#
            let ltr = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).flipsForRightToLeft().frame(width: 24, height: 24)"#)
            let rtl = try shot(root, icons, #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).flipsForRightToLeft().frame(width: 24, height: 24)"#, mock: rtlMock)
            let expectedRTL = try shot(root, icons, #"Image("icon.optionLock").tint(.red).flipsForRightToLeft().frame(width: 24, height: 24)"#, mock: rtlMock)
            XCTAssertEqual(rtl, expectedRTL)
            XCTAssertNotEqual(rtl, ltr)

            let expectedRed = try shot(root, icons, #"Image("icon.optionLock").tint(.red).frame(width: 24, height: 24)"#)
            let childPage = root.appendingPathComponent("child.loom"), parentPage = root.appendingPathComponent("parent.loom"), nestedOut = root.appendingPathComponent("nested.png")
            try ("meta background = \"#ffffff\"\n" + #"Image("no.such.symbol").symbol(fallback: "icon.optionLock").color(.red).frame(width: 24, height: 24)"#).write(to: childPage, atomically: true, encoding: .utf8)
            try ("meta background = \"#ffffff\"\n" + #"Media("screen:child").frame(width: 24, height: 24)"#).write(to: parentPage, atomically: true, encoding: .utf8)
            let child = try Screen(Options([childPage.path, "--icons", icons.path, "--size", "24x24", "--scale", "1"]))
            let parentOptions = try Options([parentPage.path, "--size", "24x24", "--scale", "1", "--shot", nestedOut.path])
            let parent = try Screen(parentOptions)
            parent.embedded = { $0 == "screen:child" ? child : nil }
            XCTAssertTrue(try Desktop.run(parent, parentOptions))
            XCTAssertEqual(try Data(contentsOf: nestedOut), expectedRed)

            let listPage = root.appendingPathComponent("list.loom")
            try """
            ScrollView {
                List(spacing: 0) {
                    for row in range(30) key row {
                        Image(row % 3 == 0 ? "no.such.symbol" : row % 3 == 1 ? "icon.directLock" : "missing.symbol")
                            .symbol(fallback: row % 3 == 2 ? "" : "icon.optionLock")
                            .color(.red).frame(width: 24, height: 24)
                    }
                }
            }
            """.write(to: listPage, atomically: true, encoding: .utf8)
            let listScreen = try Screen(Options([listPage.path, "--icons", icons.path, "--size", "48x72"]))
            var byY: [Int: String] = [:]
            listScreen.draw { name, canvas, rect in
                byY[Int(canvas.t.apply(rect.origin).y.rounded())] = name
                return true
            }
            listScreen.frame(CGSize(width: 48, height: 72), scale: 1, time: 0)
            XCTAssertEqual(byY[0], "icon.optionLock")
            XCTAssertEqual(byY[24], "icon.directLock")
            XCTAssertNil(byY[48])

            byY.removeAll()
            listScreen.scroll(CGPoint(x: 12, y: 12), dx: 0, dy: -240, precise: true)
            listScreen.frame(CGSize(width: 48, height: 72), scale: 1, time: 1)
            XCTAssertEqual(byY[0], "icon.directLock")
            XCTAssertNil(byY[24])
            XCTAssertEqual(byY[48], "icon.optionLock")

            byY.removeAll()
            listScreen.scroll(CGPoint(x: 12, y: 12), dx: 0, dy: 240, precise: true)
            listScreen.frame(CGSize(width: 48, height: 72), scale: 1, time: 2)
            XCTAssertEqual(byY[0], "icon.optionLock")
            XCTAssertEqual(byY[24], "icon.directLock")
            XCTAssertNil(byY[48])
        }
    }
}
