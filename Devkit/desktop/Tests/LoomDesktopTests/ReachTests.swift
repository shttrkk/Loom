@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ReachTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100)

    private func lay(_ source: String) throws -> (LoomLayoutSession, (String) throws -> Element) {
        let type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: Images(icons: nil, media: nil))
        let session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
        return (session, { id in
            var found: Element?
            session.layout(in: self.size).forEachDescendant { if $0.style.id == id { found = $0 } }
            return try XCTUnwrap(found)
        })
    }

    private func painter() throws -> Painter {
        let images = try Images(icons: nil, media: nil)
        return Painter(type: try Typesetter(palette: Palette(file: nil, name: "Day"), images: images), images: images)
    }

    private func holds(_ inside: String, height: Int = 40) throws -> Bool {
        let (_, find) = try lay("VStack { ZStack { \(inside) }.id(\"box\").frame(width: 40, height: \(height)) }")
        return Reach.holds(try find("box"))
    }

    func testAnElementHoldsWhatIsDrawnNearIt() throws {
        XCTAssertTrue(try holds("Text(\"one\")"))
        XCTAssertTrue(try holds("Rect().frame(width: 20, height: 20).offset(x: 30, y: -30)"))
        XCTAssertTrue(try holds("Rect().frame(width: 20, height: 20).offset(x: 300, y: 0).hidden()"))
        XCTAssertTrue(try holds("ZStack { Rect().frame(width: 20, height: 20).offset(x: 300, y: 0) }.frame(width: 30, height: 30).clip()"))
        XCTAssertFalse(try holds("Rect().frame(width: 20, height: 20).offset(x: 300, y: 0)"))
        XCTAssertFalse(try holds("ZStack { Rect().frame(width: 20, height: 20).offset(x: 300, y: 0) }"))
        XCTAssertFalse(try holds("Rect().frame(width: 30, height: 30).scale(8)"))
        XCTAssertFalse(try holds("ZStack { Text(\"one\") }.background(.card).shadow(40)"))
        XCTAssertFalse(try holds("ScrollView { Text(\"one\") }.shadow(4)"))
        XCTAssertFalse(try holds("Rect().frame(width: 40, height: 40).offset(x: 140).shadow(-27)"))
        XCTAssertFalse(try holds("Rect().frame(width: 20, height: 20).border(.blue, leading: 180)"))
        XCTAssertFalse(try holds("ZStack { Text(\"one\") }.frame(width: 10, height: 10).glass().scale(8)"))
        XCTAssertTrue(try holds("Rect().frame(width: 10, height: 10).scale(3)", height: 1000))
        XCTAssertFalse(try holds("Rect().frame(width: 10, height: 10).scale(x: 1, y: 9)", height: 1000))
        XCTAssertTrue(try holds("ViewThatFits { Text(\"one\"); ZStack { Rect().frame(width: 20, height: 20).offset(x: 300, y: 0) } }"))
        XCTAssertFalse(try holds("ViewThatFits { ZStack { Rect().frame(width: 20, height: 20).offset(x: 300, y: 0) }; Text(\"one\") }"))
    }

    func testOneLookSettlesEverythingInside() throws {
        let (_, find) = try lay("""
        VStack {
            ZStack {
                ZStack { ZStack { Rect().frame(width: 20, height: 20).offset(x: 300, y: 0) }.id("inner").frame(width: 40, height: 40) }.id("middle").frame(width: 40, height: 40)
                ZStack { Text("one") }.id("near").frame(width: 40, height: 40)
            }.id("outer").frame(width: 40, height: 40)
        }
        """)
        XCTAssertFalse(Reach.holds(try find("outer")))
        XCTAssertEqual(try ["outer", "middle", "inner", "near"].map { try find($0).cullPlain }, [2, 2, 2, 1])
        XCTAssertFalse(try ["outer", "middle", "inner", "near"].contains { try find($0).touched })
    }

    func testAnOffscreenElementIsLookedIntoOnlyWhenNeeded() throws {
        for (inside, outside, drawn, visited) in [("", "", 0, false), (".offset(x: 0, y: -400)", "", 1, true), ("", ".scale(2)", 0, false), ("", ".scale(x: 1, y: 2)", 0, true)] {
            let painter = try painter()
            let (session, find) = try lay("""
            ZStack {
                ZStack { ZStack { Image("probe").frame(width: 20, height: 20) }.id("inner")\(inside) }.frame(width: 40, height: 40)\(outside).offset(x: 0, y: 400)
            }.fillWidth().fillHeight()
            """)
            let inner = try find("inner")
            var count = 0
            painter.art = { _, _, _ in count += 1; return true }
            _ = painter.paint(session.layout(in: size), size: size, background: .clear)
            XCTAssertEqual(count, drawn, inside + outside)
            XCTAssertEqual(inner.renderObject != nil, visited, inside + outside)
        }
    }

    func testATapFarFromAnElementLooksInsideOnlyWhenItReachesThere() throws {
        let screen = try Screen(document: try LoomCompiler.compile("""
        state away = 0
        ZStack(align: .topLeading) {
            ZStack { ZStack { Rect().frame(width: 20, height: 20).onTap { emit("tap") } }.id("inner").offset(x: away, y: 0) }.frame(width: 20, height: 20)
        }.fillWidth().fillHeight()
        """), title: "", size: size, state: [:])
        var inner: Element?
        for (away, reaches) in [(0, false), (140, true), (0, false)] {
            screen.change(0) { $0.set("away", .int(away)) }
            screen.frame(size, scale: 1, time: 0)
            screen.change(0) { $0.root.forEachDescendant { if $0.style.id == "inner" { inner = $0 } } }
            let inner = try XCTUnwrap(inner)
            inner.renderObject = nil
            XCTAssertEqual(screen.hit(CGPoint(x: 150, y: 10), Screen.interactive) != nil, reaches)
            XCTAssertEqual(inner.renderObject != nil, reaches)
        }
    }

    func testTheEdgeOfAMirroredChildTakesTaps() throws {
        let screen = try Screen(document: try LoomCompiler.compile("""
        ZStack(align: .topLeading) {
            ZStack { Rect().frame(width: 40, height: 40).offset(x: 60, y: 0).scale(x: -1, y: 1).onTap { emit("tap") } }.frame(width: 40, height: 40)
        }.fillWidth().fillHeight()
        """), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertNotNil(screen.hit(CGPoint(x: 100, y: 20), Screen.interactive))
        XCTAssertNil(screen.hit(CGPoint(x: 101, y: 20), Screen.interactive))
    }

    func testAChangeInsideIsNoticed() throws {
        let (session, find) = try lay("""
        state far = 0
        state gap = 0
        VStack {
            ZStack { ZStack { Rect().frame(width: 20, height: 20).offset(x: far, y: 0) } }.id("moved").frame(width: 40, height: 40)
            ZStack { HStack { Rect().frame(width: gap, height: 10); ZStack { Rect().frame(width: 10, height: 10) } } }.id("pushed").frame(width: 40, height: 40)
        }
        """)
        for id in ["moved", "pushed"] { XCTAssertTrue(Reach.holds(try find(id)), id) }
        session.runtime.set("far", .int(300))
        XCTAssertFalse(Reach.holds(try find("moved")))
        XCTAssertTrue(Reach.holds(try find("pushed")))
        session.runtime.set("gap", .int(300))
        XCTAssertFalse(Reach.holds(try find("pushed")))
        session.runtime.set("far", .int(0))
        session.runtime.set("gap", .int(0))
        for id in ["moved", "pushed"] { XCTAssertTrue(Reach.holds(try find(id)), id) }
    }

    func testAViewMovedWhilePaintingKeepsItsParentsDrawn() throws {
        let painter = try painter()
        let (session, find) = try lay("""
        ZStack {
            ZStack { Image("probe").id("probe").frame(width: 20, height: 20).pressScale(40).onTap { emit("tap") } }.frame(width: 40, height: 40).offset(x: 0, y: 400)
        }.fillWidth().fillHeight()
        """)
        let probe = try find("probe"), root = session.layout(in: size)
        var drawn = 0
        painter.art = { _, _, _ in drawn += 1; return true }
        func painted(at time: Double) -> Int {
            drawn = 0
            painter.time = time
            _ = painter.paint(root, size: size, background: .clear)
            return drawn
        }
        XCTAssertEqual(painted(at: 0), 0)
        painter.presses.begin(probe, at: 1, reducesMotion: false)
        XCTAssertEqual([1, 2, 3].map(painted), [0, 1, 1])
        painter.presses.end(at: 3)
        XCTAssertEqual([3, 4].map(painted), [1, 0])
    }
}
