@testable import LoomDesktop
import LoomCompiler
import XCTest

final class AppearanceTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)

    private func open(_ source: String) throws -> Screen {
        try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
    }

    func testRootAppearsOnceAndCanCreateAnotherView() throws {
        let screen = try open("""
        state ready = false
        VStack {
            if ready { Text("Loaded").onAppear { emit("child") } }
        }.onAppear { emit("root"); ready = true }
        """)
        var events: [String] = []
        screen.emitted = { name, _ in events.append(name); return true }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(events, ["root", "child"])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(events, ["root", "child"])
    }

    func testRemovalRunsBeforeTheReplacementAppears() throws {
        let screen = try open("""
        state done = false
        VStack {
            if done { Text("Ready").onAppear { emit("in") } }
            else { Text("Loading").onDisappear { emit("out") } }
        }
        """)
        var events: [String] = []
        screen.emitted = { name, _ in events.append(name); return true }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(events.isEmpty)
        screen.show(["done": .bool(true)])
        screen.frame(size, scale: 1, time: 1)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(events, ["out", "in"])
    }

    func testLazyRowsReportOnlyRemovedAndAddedKeys() throws {
        let screen = try open("""
        state items = [1, 2]
        ScrollView {
            LazyVStack {
                for it in items key it {
                    Text("Row").frame(height: 40)
                        .onAppear { emit("in", it) }
                        .onDisappear { emit("out", it) }
                }
            }.onAppear { emit("list") }
        }.frame(width: 200, height: 200)
        """)
        var events: [String] = []
        screen.emitted = { events.append($0 + ($1.first?.text ?? "")); return true }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(events.sorted(), ["in1", "in2", "list"])
        events.removeAll()
        screen.show(["items": .list([.int(2), .int(1)])])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertTrue(events.isEmpty)
        screen.show(["items": .list([.int(2), .int(3)])])
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(events, ["out1", "in3"])
    }

    func testRowsScrolledFarAwayReportTheirOwnItems() throws {
        let screen = try open("""
        ScrollView {
            List { for it in range(0, 100) key it { Text("Row").frame(height: 60).onAppear { emit("in", it) }.onDisappear { emit("out", it) } } }
        }.frame(width: 200, height: 200)
        """)
        var visible = Set<String>()
        screen.emitted = { name, args in
            let item = args.map(\.text).joined()
            if name == "in" { XCTAssertTrue(visible.insert(item).inserted) } else { XCTAssertNotNil(visible.remove(item)) }
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        let first = visible
        XCTAssertTrue(first.contains("0"))
        screen.key("end", modifiers: 0)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertTrue(visible.contains("99"))
        XCTAssertTrue(visible.isDisjoint(with: first))
        screen.key("home", modifiers: 0)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertTrue(visible.isSuperset(of: first))
        XCTAssertFalse(visible.contains("99"))
    }
}
