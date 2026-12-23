import LoomCompiler
import LoomCore
import XCTest

final class LazyRowAppearanceTests: XCTestCase {
    private final class Events: LoomRuntimeDelegate {
        var names: [String] = []

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { names.append(name + args.map(\.text).joined()) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

        func take(_ prefix: String) -> Set<String> {
            let found = names.filter { $0.hasPrefix(prefix) }
            names.removeAll { $0.hasPrefix(prefix) }
            XCTAssertEqual(Set(found).count, found.count)
            return Set(found.map { String($0.dropFirst(prefix.count)) })
        }
    }

    private let size = CGSize(width: 200, height: 100)
    private let events = Events()

    private func open(_ source: String) throws -> LoomLayoutSession {
        let session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: FixedMeasurer(), trust: .app, visibleRowsOnly: true)
        session.runtime.delegate = events
        settle(session)
        return session
    }

    private func settle(_ session: LoomLayoutSession) {
        repeat { session.layout(in: size) } while session.runAppearanceHandlers()
    }

    private func list(_ session: LoomLayoutSession, in kind: NodeKind) throws -> (scroll: Element, list: Element) {
        let list = try XCTUnwrap(session.runtime.lazyForEaches.first { $0.layoutParent?.kind == (kind == .hscroll ? .hlist : .list) })
        return (try XCTUnwrap(sequence(first: list, next: \.parent).first { $0.kind == kind }), list)
    }

    private func keys(_ list: Element) -> Set<String> { Set(list.children.map(\.key.text)) }

    private func assertReports(_ session: LoomLayoutSession, _ list: Element, after scroll: () -> Void, line: UInt = #line) {
        let before = keys(list)
        _ = events.take("in")
        scroll()
        settle(session)
        let after = keys(list)
        XCTAssertNotEqual(before, after, line: line)
        XCTAssertEqual(events.take("out"), before.subtracting(after), line: line)
        XCTAssertEqual(events.take("in"), after.subtracting(before), line: line)
    }

    private let column = """
    ScrollView {
        List { for it in range(0, 100) key it { VStack { Text("\\(it)").frame(height: 40).onAppear { emit("in", it) }.onDisappear { emit("out", it) } } } }
    }
    """

    func testAFarJumpReportsTheReleasedRows() throws {
        let session = try open(column), (scroll, list) = try list(session, in: .scroll)
        for offset in [scroll.maxScrollOffset, 0, 1500, 1800, 60] {
            assertReports(session, list, after: { scroll.scrollOffset.y = offset })
        }
    }

    func testAListInsideARowReportsItsOwnRows() throws {
        let session = try open("""
        ScrollView {
            List { for outer in [1] key outer {
                ScrollView(.horizontal) {
                    List(.horizontal) { for it in range(0, 100) key it { Text("\\(it)").frame(width: 80, height: 40).onAppear { emit("in", it) }.onDisappear { emit("out", it) } } }
                }.frame(height: 40)
            } }
        }
        """)
        let (scroll, list) = try list(session, in: .hscroll)
        for offset in [7000, 0, 3000, 3600] as [CGFloat] {
            assertReports(session, list, after: { scroll.scrollOffset.x = offset })
        }
    }

    func testAHandlerRemovedWithItsRowKeepsTheItem() throws {
        let session = try open("""
        state loading = true
        ScrollView {
            List { for it in range(0, 100) key it { VStack { if loading { Text("\\(it)").onDisappear { emit("out", it) } } }.frame(height: 40) } }
        }
        """)
        let (scroll, list) = try list(session, in: .scroll), first = keys(list)
        session.runtime.set("loading", .bool(false))
        scroll.scrollOffset.y = scroll.maxScrollOffset
        settle(session)
        XCTAssertEqual(events.take("out"), first)
    }

    func testReportedRowsAreUsedAgain() throws {
        let session = try open(column), (scroll, list) = try list(session, in: .scroll)
        let first = Set(list.children.map { ObjectIdentifier($0) })
        scroll.scrollOffset.y = scroll.maxScrollOffset
        settle(session)
        XCTAssertTrue(first.isDisjoint(with: list.children.map { ObjectIdentifier($0) }))
        scroll.scrollOffset.y = 1500
        settle(session)
        XCTAssertFalse(first.isDisjoint(with: list.children.map { ObjectIdentifier($0) }))
    }
}
