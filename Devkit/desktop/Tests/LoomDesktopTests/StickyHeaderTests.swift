@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class StickyHeaderTests: XCTestCase {
    private let size = CGSize(width: 240, height: 120)

    private struct Drawn: Equatable {
        let name: String
        let x: Int
        let y: Int
    }

    private func open(_ source: String, size: CGSize? = nil, state: [String: Value] = [:], rightToLeft: Bool = false) throws -> Screen {
        try Screen(document: try LoomCompiler.compile(source), title: "", size: size ?? self.size, state: state, rightToLeft: rightToLeft)
    }

    private func painted(_ screen: Screen, size: CGSize? = nil, at time: Double = 0) -> [Drawn] {
        var log: [Drawn] = []
        screen.draw { name, canvas, rect in
            let corner = canvas.t.apply(rect.origin)
            log.append(Drawn(name: name, x: Int(corner.x.rounded()), y: Int(corner.y.rounded())))
            return true
        }
        screen.frame(size ?? self.size, scale: 1, time: time)
        return log
    }

    private func click(_ screen: Screen, _ x: Double, _ y: Double) -> [String] {
        var events: [String] = []
        screen.emitted = { _, args in
            events.append(args.first?.text ?? "")
            return true
        }
        let point = CGPoint(x: x, y: y)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        return events
    }

    private func twoSectionRows() -> Value {
        .list([
            .record(["id": .string("a"), "h": .bool(true)]),
            .record(["id": .string("1"), "h": .bool(false)]),
            .record(["id": .string("2"), "h": .bool(false)]),
            .record(["id": .string("3"), "h": .bool(false)]),
            .record(["id": .string("b"), "h": .bool(true)]),
            .record(["id": .string("4"), "h": .bool(false)]),
            .record(["id": .string("5"), "h": .bool(false)]),
            .record(["id": .string("6"), "h": .bool(false)]),
        ])
    }

    func testListStickyHeaderPinsPushesAndTakesClicks() throws {
        let screen = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, state: ["rows": twoSectionRows()])

        let initial = painted(screen, at: 0)
        XCTAssertEqual(initial.first, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertEqual(click(screen, 20, 15), ["a"])
        XCTAssertEqual(click(screen, 20, 45), ["1"])

        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -50, precise: true)
        let pinned = painted(screen, at: 1)
        XCTAssertEqual(pinned.last, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertEqual(pinned.filter { $0.name == "r-a" }.count, 1)
        XCTAssertEqual(click(screen, 20, 15), ["a"])
        XCTAssertEqual(click(screen, 20, 25), ["a"])
        XCTAssertEqual(click(screen, 20, 35), ["2"])

        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -85, precise: true)
        let pushed = painted(screen, at: 2)
        XCTAssertEqual(pushed.last, Drawn(name: "r-a", x: 0, y: -15))
        XCTAssertTrue(pushed.contains(Drawn(name: "r-b", x: 0, y: 15)))
        XCTAssertEqual(click(screen, 20, 10), ["a"])
        XCTAssertEqual(click(screen, 20, 20), ["b"])

        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -30, precise: true)
        let second = painted(screen, at: 3)
        XCTAssertEqual(second.last, Drawn(name: "r-b", x: 0, y: 0))
        XCTAssertEqual(click(screen, 20, 15), ["b"])
        XCTAssertEqual(click(screen, 20, 35), ["4"])

        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: 165, precise: true)
        let back = painted(screen, at: 4)
        XCTAssertEqual(back.first, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertEqual(click(screen, 20, 15), ["a"])
    }

    func testFixedStickyHeaderDoesNotPushOffAndStaysAboveFollowingContent() throws {
        let screen = try open("""
        state rows = []
        ScrollView {
            VStack(spacing: 0) {
                List(spacing: 0) {
                    for r in rows key r.id {
                        Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h ? "fixed" : false).onTap { emit("tap", r.id) }
                    }
                }
                Media("footer").frame(height: 120).fillWidth().onTap { emit("tap", "footer") }
            }
        }
        """, state: ["rows": twoSectionRows()])

        _ = painted(screen, at: 0)
        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -135, precise: true)
        let noPush = painted(screen, at: 1)
        XCTAssertEqual(noPush.last, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertEqual(click(screen, 20, 20), ["a"])
        XCTAssertEqual(click(screen, 20, 35), ["b"])

        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -165, precise: true)
        let overFooter = painted(screen, at: 2)
        XCTAssertEqual(overFooter.last, Drawn(name: "r-b", x: 0, y: 0))
        XCTAssertTrue(overFooter.contains(Drawn(name: "footer", x: 0, y: 0)))
        XCTAssertEqual(click(screen, 20, 15), ["b"])
        XCTAssertEqual(click(screen, 20, 50), ["footer"])
    }

    func testLazyGridStickyAndSectionHeaders() throws {
        let items = Value.list([
            .record(["id": .string("s0"), "kind": .string("sticky")]),
            .record(["id": .string("c1"), "kind": .string("cell")]),
            .record(["id": .string("c2"), "kind": .string("cell")]),
            .record(["id": .string("c3"), "kind": .string("cell")]),
            .record(["id": .string("c4"), "kind": .string("cell")]),
            .record(["id": .string("sec"), "kind": .string("section")]),
            .record(["id": .string("c5"), "kind": .string("cell")]),
            .record(["id": .string("c6"), "kind": .string("cell")]),
            .record(["id": .string("s1"), "kind": .string("sticky")]),
            .record(["id": .string("c7"), "kind": .string("cell")]),
            .record(["id": .string("c8"), "kind": .string("cell")]),
            .record(["id": .string("c9"), "kind": .string("cell")]),
            .record(["id": .string("c10"), "kind": .string("cell")]),
        ])
        for fixed in [false, true] {
            let mode = fixed ? #""fixed""# : "true"
            let screen = try open("""
            state items = []
            ScrollView {
                LazyGrid(columns: 2, spacing: 10, rowSpacing: 10) {
                    for it in items key it.id {
                        if it.kind == "sticky" {
                            Media("g-\\(it.id)").frame(height: 30).fillWidth().sticky(\(mode)).onTap { emit("tap", it.id) }
                        } else if it.kind == "section" {
                            Media("g-\\(it.id)").frame(height: 30).fillWidth().section().onTap { emit("tap", it.id) }
                        } else {
                            Media("g-\\(it.id)").frame(height: 50).fillWidth().onTap { emit("tap", it.id) }
                        }
                    }
                }
            }
            """, size: CGSize(width: 210, height: 120), state: ["items": items])

            let gridSize = CGSize(width: 210, height: 120)
            _ = painted(screen, size: gridSize, at: 0)

            screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -170, precise: true)
            let pastSection = painted(screen, size: gridSize, at: 1)
            XCTAssertEqual(pastSection.last, Drawn(name: "g-s0", x: 0, y: 0))
            XCTAssertTrue(pastSection.contains(Drawn(name: "g-sec", x: 0, y: -10)))
            XCTAssertEqual(click(screen, 20, 15), ["s0"])

            screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -75, precise: true)
            let zone = painted(screen, size: gridSize, at: 2)
            XCTAssertEqual(zone.last, Drawn(name: "g-s0", x: 0, y: fixed ? 0 : -15))
            XCTAssertEqual(click(screen, 20, 10), ["s0"])
            XCTAssertEqual(click(screen, 20, 20), [fixed ? "s0" : "s1"])
            XCTAssertEqual(click(screen, 20, 35), ["s1"])

            screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -30, precise: true)
            let next = painted(screen, size: gridSize, at: 3)
            XCTAssertEqual(next.last, Drawn(name: "g-s1", x: 0, y: 0))
            XCTAssertEqual(click(screen, 20, 15), ["s1"])
        }
    }

    func testListPaddingAndScrollContentInsetsPinAtTheInset() throws {
        let insetSize = CGSize(width: 240, height: 160)
        let screen = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h).onTap { emit("tap", r.id) }
                }
            }.padding(top: 20)
        }.contentInsets(top: 40)
        """, size: insetSize, state: ["rows": twoSectionRows()])

        let start = painted(screen, size: insetSize, at: 0)
        XCTAssertEqual(start.first, Drawn(name: "r-a", x: 0, y: 60))

        screen.scroll(CGPoint(x: 20, y: 80), dx: 0, dy: -10, precise: true)
        let before = painted(screen, size: insetSize, at: 1)
        XCTAssertEqual(before.first, Drawn(name: "r-a", x: 0, y: 50))

        screen.scroll(CGPoint(x: 20, y: 80), dx: 0, dy: -40, precise: true)
        let pinned = painted(screen, size: insetSize, at: 2)
        XCTAssertEqual(pinned.last, Drawn(name: "r-a", x: 0, y: 40))
        XCTAssertEqual(click(screen, 20, 25), [])
        XCTAssertEqual(click(screen, 20, 55), ["a"])
        XCTAssertEqual(click(screen, 20, 75), ["1"])
    }

    func testFarScrollRealizesAndKeepsOffscreenStickyHeader() throws {
        var bottomItems: [Value] = [.record(["id": .string("h0"), "h": .bool(true)])]
        for i in 1..<200 { bottomItems.append(.record(["id": .string("r\(i)"), "h": .bool(false)])) }

        let anchored = try open("""
        state rows = []
        ScrollView(anchor: .bottom) {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, state: ["rows": .list(bottomItems)])

        XCTAssertEqual(painted(anchored, at: 0).last, Drawn(name: "r-h0", x: 0, y: 0))
        XCTAssertEqual(click(anchored, 20, 15), ["h0"])
        XCTAssertEqual(click(anchored, 20, 95), ["r199"])
        XCTAssertEqual(painted(anchored, at: 1).last, Drawn(name: "r-h0", x: 0, y: 0))
        XCTAssertEqual(click(anchored, 20, 15), ["h0"])

        var jumpItems: [Value] = []
        for i in 0..<200 {
            let header = i == 0 || i == 100
            jumpItems.append(.record(["id": .string(header ? "h\(i)" : "r\(i)"), "h": .bool(header)]))
        }
        let jumped = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, state: ["rows": .list(jumpItems)])

        _ = painted(jumped, at: 0)
        jumped.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -4500, precise: true)
        XCTAssertEqual(painted(jumped, at: 1).last, Drawn(name: "r-h100", x: 0, y: 0))
        XCTAssertEqual(click(jumped, 20, 15), ["h100"])
        XCTAssertEqual(painted(jumped, at: 2).last, Drawn(name: "r-h100", x: 0, y: 0))
        XCTAssertEqual(click(jumped, 20, 15), ["h100"])
    }

    func testStateChangesEmptyListAndReusedRowsClearStalePins() throws {
        let screen = try open("""
        state pin = true
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(pin && r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, state: ["rows": twoSectionRows()])

        _ = painted(screen, at: 0)
        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -50, precise: true)
        XCTAssertEqual(painted(screen, at: 1).last, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertEqual(click(screen, 20, 15), ["a"])

        screen.show(["pin": .bool(false)])
        let unpinned = painted(screen, at: 2)
        XCTAssertNotEqual(unpinned.last?.name, "r-a")
        XCTAssertEqual(click(screen, 20, 15), ["1"])

        screen.show(["pin": .bool(true)])
        XCTAssertEqual(painted(screen, at: 3).last, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertEqual(click(screen, 20, 15), ["a"])

        let withoutFirstHeader = Value.list([
            .record(["id": .string("1"), "h": .bool(false)]),
            .record(["id": .string("2"), "h": .bool(false)]),
            .record(["id": .string("3"), "h": .bool(false)]),
            .record(["id": .string("4"), "h": .bool(false)]),
            .record(["id": .string("5"), "h": .bool(false)]),
        ])
        screen.show(["rows": withoutFirstHeader])
        let replaced = painted(screen, at: 4)
        XCTAssertFalse(replaced.contains { $0.name == "r-a" })
        XCTAssertNotEqual(click(screen, 20, 15), ["a"])

        screen.show(["rows": .list([])])
        XCTAssertEqual(painted(screen, at: 5), [])
        XCTAssertEqual(click(screen, 20, 15), [])
    }

    func testHiddenDisabledBusyAndHorizontalLists() throws {
        let hiddenList = try open("""
        state hide = false
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h).onTap { emit("tap", r.id) }
                }
            }.hidden(hide)
        }
        """, state: ["rows": twoSectionRows()])
        _ = painted(hiddenList, at: 0)
        hiddenList.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -50, precise: true)
        XCTAssertEqual(painted(hiddenList, at: 1).last, Drawn(name: "r-a", x: 0, y: 0))
        hiddenList.show(["hide": .bool(true)])
        XCTAssertEqual(painted(hiddenList, at: 2), [])
        XCTAssertEqual(click(hiddenList, 20, 15), [])

        let hiddenHeader = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().hidden(r.h).sticky(r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, state: ["rows": twoSectionRows()])
        _ = painted(hiddenHeader, at: 0)
        hiddenHeader.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -50, precise: true)
        XCTAssertFalse(painted(hiddenHeader, at: 1).contains { $0.name == "r-a" })
        XCTAssertNotEqual(click(hiddenHeader, 20, 15), ["a"])

        let busyHeader = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h).busy(r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, state: ["rows": twoSectionRows()])
        _ = painted(busyHeader, at: 0)
        busyHeader.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -50, precise: true)
        XCTAssertEqual(painted(busyHeader, at: 1).last, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertEqual(click(busyHeader, 20, 25), [])
        XCTAssertEqual(click(busyHeader, 20, 35), ["2"])

        let disabledHeader = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    if r.h {
                        Button { Media("r-\\(r.id)").frame(height: 30).fillWidth() }.disabled(true).accessibilityLabel("Head \\(r.id)").sticky().onTap { emit("tap", r.id) }
                    } else {
                        Media("r-\\(r.id)").frame(height: 40).fillWidth()
                    }
                }
            }
        }
        """, state: ["rows": twoSectionRows()])
        _ = painted(disabledHeader, at: 0)
        disabledHeader.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -50, precise: true)
        XCTAssertEqual(painted(disabledHeader, at: 1).last, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertEqual(click(disabledHeader, 20, 15), [])
        let disabledNode = try XCTUnwrap(disabledHeader.accessNodes().first { $0.label == "Head a" })
        XCTAssertFalse(disabledNode.enabled)
        XCTAssertEqual(disabledNode.frame.minY, 0)

        let horizontal = try open("""
        state rows = []
        ScrollView(.horizontal) {
            List(.horizontal, spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(width: 100, height: 120).sticky(r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, state: ["rows": twoSectionRows()])
        _ = painted(horizontal, at: 0)
        horizontal.scroll(CGPoint(x: 20, y: 20), dx: -150, dy: 0, precise: true)
        let shifted = painted(horizontal, at: 1)
        XCTAssertFalse(shifted.contains(Drawn(name: "r-a", x: 0, y: 0)))
        XCTAssertEqual(click(horizontal, 20, 60), ["1"])
    }

    func testRightToLeftAccessibilityAndTooltipsOnPinnedHeader() throws {
        let rtlSize = CGSize(width: 200, height: 120)
        let screen = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    if r.h {
                        HStack(spacing: 0) {
                            Media("start-\\(r.id)").frame(width: 100, height: 30).accessibilityLabel("Start \\(r.id)").tooltip("Header tip").onTap { emit("tap", "start-\\(r.id)") }
                            Media("end-\\(r.id)").frame(width: 100, height: 30).accessibilityLabel("End \\(r.id)").onTap { emit("tap", "end-\\(r.id)") }
                        }.sticky()
                    } else {
                        Media("r-\\(r.id)").frame(height: 40).fillWidth().onTap { emit("tap", r.id) }
                    }
                }
            }
        }
        """, size: rtlSize, state: ["rows": twoSectionRows()], rightToLeft: true)

        _ = painted(screen, size: rtlSize, at: 0)
        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -60, precise: true)
        let drawn = painted(screen, size: rtlSize, at: 1)
        XCTAssertEqual(Array(drawn.suffix(2)), [Drawn(name: "start-a", x: 100, y: 0), Drawn(name: "end-a", x: 0, y: 0)])
        XCTAssertEqual(click(screen, 150, 15), ["start-a"])
        XCTAssertEqual(click(screen, 50, 15), ["end-a"])

        let nodes = screen.accessNodes()
        XCTAssertEqual(nodes.first { $0.label == "Start a" }?.frame, CGRect(x: 100, y: 0, width: 100, height: 30))
        XCTAssertEqual(nodes.first { $0.label == "End a" }?.frame, CGRect(x: 0, y: 0, width: 100, height: 30))

        screen.move(CGPoint(x: 150, y: 15), held: false)
        screen.frame(rtlSize, scale: 1, time: 2.5)
        XCTAssertEqual(screen.tooltip?.text, "Header tip")
    }

    func testNestedScreensWithStickyHeaders() throws {
        let outerSize = CGSize(width: 240, height: 160)
        let host = try open("""
        VStack(spacing: 0) {
            Rect().frame(height: 40).fillWidth()
            Media("screen:child").frame(height: 120).fillWidth()
        }
        """, size: outerSize)
        let child = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().accessibilityLabel(r.id).sticky(r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, size: size, state: ["rows": twoSectionRows()])
        var childDrawn: [Drawn] = []
        var childEvents: [String] = []
        child.draw { name, canvas, rect in
            let corner = canvas.t.apply(rect.origin)
            childDrawn.append(Drawn(name: name, x: Int(corner.x.rounded()), y: Int(corner.y.rounded())))
            return true
        }
        child.emitted = { _, args in
            childEvents.append(args.first?.text ?? "")
            return true
        }
        host.embedded = { $0 == "screen:child" ? child : nil }
        host.frame(outerSize, scale: 1, time: 0)
        host.scroll(CGPoint(x: 50, y: 80), dx: 0, dy: -60, precise: true)
        childDrawn.removeAll()
        host.frame(outerSize, scale: 1, time: 1)
        XCTAssertEqual(childDrawn.last, Drawn(name: "r-a", x: 0, y: 40))
        XCTAssertEqual(host.accessNodes().first { $0.label == "a" }?.frame.minY, 40)
        host.down(CGPoint(x: 50, y: 55), button: 0, clicks: 1, modifiers: 0)
        host.up(CGPoint(x: 50, y: 55), button: 0, clicks: 1, modifiers: 0)
        host.down(CGPoint(x: 50, y: 80), button: 0, clicks: 1, modifiers: 0)
        host.up(CGPoint(x: 50, y: 80), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(childEvents, ["a", "2"])

        let listWithChildHeader = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    if r.h {
                        Media("screen:header-\\(r.id)").frame(height: 30).fillWidth().sticky()
                    } else {
                        Media("r-\\(r.id)").frame(height: 40).fillWidth().onTap { emit("tap", r.id) }
                    }
                }
            }
        }
        """, state: ["rows": twoSectionRows()])
        let headerScreen = try open("""
        Media("inner").fillWidth().fillHeight().onTap { emit("tap", "inner") }
        """, size: CGSize(width: 240, height: 30))
        var headerDrawn: [Drawn] = []
        var headerEvents: [String] = []
        headerScreen.draw { name, canvas, rect in
            let corner = canvas.t.apply(rect.origin)
            headerDrawn.append(Drawn(name: name, x: Int(corner.x.rounded()), y: Int(corner.y.rounded())))
            return true
        }
        headerScreen.emitted = { _, args in
            headerEvents.append(args.first?.text ?? "")
            return true
        }
        listWithChildHeader.embedded = { $0 == "screen:header-a" ? headerScreen : nil }
        listWithChildHeader.frame(size, scale: 1, time: 0)
        listWithChildHeader.scroll(CGPoint(x: 50, y: 50), dx: 0, dy: -60, precise: true)
        headerDrawn.removeAll()
        listWithChildHeader.frame(size, scale: 1, time: 1)
        XCTAssertEqual(headerDrawn, [Drawn(name: "inner", x: 0, y: 0)])
        XCTAssertEqual(click(listWithChildHeader, 50, 15), [])
        XCTAssertEqual(headerEvents, ["inner"])
        XCTAssertEqual(click(listWithChildHeader, 50, 45), ["2"])
    }

    func testOddScrollAndInsetInputsAndIdleFrames() throws {
        let screen = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h).onTap { emit("tap", r.id) }
                }
            }
        }
        """, state: ["rows": twoSectionRows()])
        _ = painted(screen, at: 0)
        for delta in [Double.nan, .infinity, -.infinity] {
            screen.scroll(CGPoint(x: 20, y: 20), dx: delta, dy: delta, precise: true)
        }
        XCTAssertEqual(painted(screen, at: 1).first, Drawn(name: "r-a", x: 0, y: 0))

        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -1e12, precise: true)
        XCTAssertEqual(painted(screen, at: 2).last, Drawn(name: "r-b", x: 0, y: 0))
        XCTAssertEqual(click(screen, 20, 15), ["b"])

        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: 1e12, precise: true)
        XCTAssertEqual(painted(screen, at: 3).first, Drawn(name: "r-a", x: 0, y: 0))

        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -50, precise: true)
        let resting = painted(screen, at: 5)
        XCTAssertEqual(resting.last, Drawn(name: "r-a", x: 0, y: 0))
        XCTAssertNil(screen.clock.next)
        XCTAssertEqual(painted(screen, at: 6), resting)

        let negativeInset = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    Media("r-\\(r.id)").frame(height: r.h ? 30 : 40).fillWidth().sticky(r.h).onTap { emit("tap", r.id) }
                }
            }
        }.contentInsets(top: -20)
        """, state: ["rows": twoSectionRows()])
        _ = painted(negativeInset, at: 0)
        negativeInset.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: -50, precise: true)
        XCTAssertEqual(painted(negativeInset, at: 1).last, Drawn(name: "r-a", x: 0, y: -20))
        XCTAssertEqual(click(negativeInset, 20, 5), ["a"])
    }
}
