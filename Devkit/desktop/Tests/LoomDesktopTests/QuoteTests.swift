@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class QuoteTests: XCTestCase {
    private let code = "[\"text\": \"site\", \"quote\": [\"id\": \"c\", \"code\": true, \"header\": \"Swift\", \"link\": \"copy\"]]"

    private func run(_ source: String, _ steps: [String] = [], drawn: @escaping (Screen) -> Void = { _ in }) throws -> (screen: Screen, pictures: [String: CGRect], events: [String]) {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 200, height: 200), state: [:])
        var pictures: [String: CGRect] = [:], events: [String] = []
        screen.draw { [unowned screen] name, _, rect in
            pictures[name] = rect
            drawn(screen)
            return true
        }
        screen.emitted = { events.append(([$0] + $1.map(\.text)).joined(separator: " ")); return true }
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: shot) }
        XCTAssertTrue(try Desktop.run(screen, Options(["quote.loom"] + steps + ["--shot", shot.path])))
        return (screen, pictures, events)
    }

    private func text(_ spans: String, _ modifiers: String = "") -> String {
        "VStack { Text(spans: [\(spans)]).font(size: 13)\(modifiers).fillWidth() }.onLink { emit(\"open\", url) }"
    }

    private func span(_ text: String, quote id: String? = nil) -> String {
        "[\"text\": \"\(text)\"" + (id.map { ", \"quote\": [\"id\": \"\($0)\"]" } ?? "") + "]"
    }

    private func layout(_ spans: String, _ modifiers: String = "", read: @escaping (TextBlock) -> Void = { _ in }) throws -> TextBlock {
        var block: TextBlock?
        _ = try run("ZStack { Text(spans: [\(spans)]).font(size: 13)\(modifiers).fillWidth() Image(\"probe\").frame(width: 1, height: 1) }") { screen in
            block = screen.hit(CGPoint(x: 100, y: 100)) { $0.kind == .text }.map { screen.type.block($0.element, width: $0.element.frame.width) }
            block.map(read)
        }
        return try XCTUnwrap(block)
    }

    private func boxes(_ block: TextBlock) -> [CGRect] { (block as? QuotedText)?.boxes.map(\.frame) ?? [] }

    func testAQuoteMovesItsLinesInAndTakesRoomAroundThem() throws {
        func rows(_ quote: String) throws -> [CGPoint] {
            let pictures = try run(text("""
            ["image": "a", "text": "*"], ["text": "\\n"], ["image": "b", "text": "*"\(quote)], ["text": "\\n"\(quote)], ["image": "c", "text": "*"\(quote)], ["text": "\\n"], ["image": "d", "text": "*"]
            """)).pictures
            let rects = try ["a", "b", "c", "d"].map { try XCTUnwrap(pictures[$0]) }
            return rects.map { CGPoint(x: $0.minX, y: $0.minY - rects[0].minY) }
        }
        let plain = try rows(""), narrow = try rows(", \"quote\": [\"id\": \"q\", \"space\": 4]"), wide = try rows(", \"quote\": [\"id\": \"q\", \"space\": 10]")
        XCTAssertEqual(plain.map(\.x), [0, 0, 0, 0])
        XCTAssertEqual(narrow.map(\.x), [0, 8, 8, 0])
        XCTAssertEqual(wide.map(\.x), [0, 20, 20, 0])
        XCTAssertEqual(narrow[2].y - narrow[1].y, plain[2].y - plain[1].y)
        XCTAssertEqual(narrow[3].y - narrow[2].y, plain[3].y - plain[2].y + 6)
        XCTAssertEqual(zip(wide, narrow).map { $0.y - $1.y }, [0, 6, 6, 15])
    }

    func testOneBoxHoldsEveryWrappedLineOfAQuote() throws {
        let words = String(repeating: "ab ", count: 60)
        var rects: [CGRect] = [], before: [CGRect] = []
        let plain = try layout(span(words)), quoted = try layout(span("before\\n") + ", " + span(words, quote: "q") + ", " + span("\\nafter")) { block in
            rects = block.rects(7, 7 + words.utf8.count) { CGPoint(x: block.lead($0, width: 200, align: .start), y: 0) }
            before = block.rects(0, 6)
        }
        let box = try XCTUnwrap(boxes(quoted).first)
        XCTAssertEqual(boxes(quoted).count, 1)
        XCTAssertTrue(plain.widths.contains { $0 > 172 })
        XCTAssertLessThanOrEqual(box.maxX, 200)
        XCTAssertTrue(quoted.widths.allSatisfy { $0 + 28 <= Double(box.width) })
        XCTAssertEqual(rects.count, quoted.lines - 2)
        XCTAssertTrue(rects.allSatisfy(box.contains))
        XCTAssertEqual(before.count, 1)
        XCTAssertFalse(before.contains(where: box.intersects))
    }

    func testEveryQuoteKeepsItsOwnBoxOfTheSameWidth() throws {
        var starts: [Int] = []
        let block = try layout([span("one", quote: "a"), span("\\n"), span("a longer line", quote: "b"), span("\\n\\nplain\\n"), span("three\\n\\n", quote: "c")].joined(separator: ", ")) { block in
            starts = (0..<block.lines).map { block.start($0) }
        }
        XCTAssertEqual(block.lines, 6)
        XCTAssertEqual(boxes(block).count, 3)
        XCTAssertEqual(Set(boxes(block).map(\.width)).count, 1)
        XCTAssertEqual((0..<block.lines).map { block.lead($0, width: 200, align: .start) }, [8, 8, 0, 0, 8, 8])
        XCTAssertEqual(starts, [0, 4, 18, 19, 25, 31])
    }

    func testTheLastAllowedLineHasNoBox() throws {
        let spans = [span("before\\n"), span("one\\ntwo\\nthree", quote: "q"), span("\\nafter")].joined(separator: ", ")
        let whole = try layout(spans)
        XCTAssertEqual([whole.lines, boxes(whole).count], [5, 1])
        XCTAssertFalse(whole.truncated)
        for (limit, count) in [(1, 0), (2, 0), (3, 1), (4, 1)] {
            let block = try layout(spans, ".lineLimit(\(limit))")
            XCTAssertEqual([block.lines, boxes(block).count], [limit, count], "limit \(limit)")
            XCTAssertTrue(block.truncated, "limit \(limit)")
        }
        XCTAssertGreaterThan(try layout(spans, ".lineLimit(2)").widths[1], whole.widths[1])
    }

    func testAMeasuredQuoteMatchesTheLaidOutOne() throws {
        let pictures = try run("""
        import text
        let spans = [\(code), \(span("\\nafter"))]
        VStack {
            Text(spans: spans).font(size: 13)
            Image("probe").frame(width: text.measure(spans, ["size": 13], 200)[0], height: text.measure(spans, ["size": 13], 200)[1])
        }
        """).pictures
        XCTAssertEqual(pictures["probe"]?.size, try layout(code + ", " + span("\\nafter")).size)
    }

    func testALinkInAQuoteOpensWhereItIsDrawn() throws {
        let source = text("[\"text\": \"site\", \"link\": \"home\", \"quote\": [\"id\": \"q\"]]")
        XCTAssertEqual(try run(source, ["--click", "5,100"]).events, [])
        XCTAssertEqual(try run(source, ["--click", "12,100"]).events, ["open home"])
    }

    func testTheHeaderOfACodeBlockOpensItsLink() throws {
        for (side, x) in [("start", 20), ("center", 100), ("end", 180)] {
            let source = text(code, ".textAlign(\"\(side)\")")
            let opened = try run(source, ["--click", "\(x),90"])
            XCTAssertEqual(opened.events, ["open copy"], side)
            XCTAssertEqual(try run(source, ["--click", "\(x),112"]).events, [], side)
            let link = try XCTUnwrap(opened.screen.accessNodes().first { $0.role == .link })
            XCTAssertEqual([link.label, link.link], ["Swift", "copy"])
            XCTAssertTrue(link.frame.contains(CGPoint(x: x, y: 90)), side)
            XCTAssertEqual(link.frame.height, 22)
        }
    }

    func testAHeaderStaysReachableBesideALinkOverTheWholeText() throws {
        let linked = code.replacingOccurrences(of: "\"text\": \"site\"", with: "\"text\": \"site\", \"link\": \"home\"")
        var links: [String] = []
        _ = try run("ZStack { \(text(linked)) Image(\"probe\").frame(width: 1, height: 1) }") { links = $0.accessNodes().compactMap(\.link) }
        XCTAssertEqual(links, ["copy", "home"])
    }

    func testAHeaderStaysInsideATextWithTallLines() throws {
        let block = try layout(code, ".lineHeight(points: 80)")
        let box = try XCTUnwrap((block as? QuotedText)?.boxes.first), header = try XCTUnwrap(box.header)
        XCTAssertGreaterThanOrEqual(header.minY, 0)
        XCTAssertLessThan(header.maxY, block.size.height)
        XCTAssertEqual(box.frame.height, 108)
    }

    func testTheLastQuoteOfALineIsShown() throws {
        let first = "[\"text\": \"one \", \"quote\": [\"id\": \"a\", \"header\": \"First\", \"link\": \"first\"]]"
        let second = "[\"text\": \"two\", \"quote\": [\"id\": \"b\", \"header\": \"Second\", \"link\": \"second\"]]"
        XCTAssertEqual(try run(text(first + ", " + second), ["--click", "20,90"]).events, ["open second"])
    }

    func testAnEmptyHeaderTakesNoRoom() throws {
        let titled = try layout(code), empty = try layout(code.replacingOccurrences(of: "Swift", with: ""))
        XCTAssertEqual(titled.size.height - empty.size.height, 20)
    }

    func testSelectionFollowsAQuoteInEveryAlignment() throws {
        for (side, x) in [("start", 20), ("center", 94), ("end", 168)] {
            let source = text(span("word", quote: "q"), ".textAlign(\"\(side)\").selectable()")
            XCTAssertEqual(try run(source, ["--select", "\(x),100,\(x),100,2"]).screen.selectedText, "word", side)
        }
    }

    func testSelectionCrossesTheEdgesOfAQuote() throws {
        let source = text([span("before\\n"), span("quoted", quote: "q"), span("\\nafter")].joined(separator: ", "), ".selectable()")
        XCTAssertEqual(try run(source, ["--select", "1,70,199,130,1"]).screen.selectedText, "before\nquoted\nafter")
        XCTAssertEqual(try run(source, ["--select", "20,100,20,100,3"]).screen.selectedText, "quoted")
    }
}
