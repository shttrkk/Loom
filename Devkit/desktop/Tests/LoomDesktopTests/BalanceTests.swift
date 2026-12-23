@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class BalanceTests: XCTestCase {
    private let words = "Messages in this chat are deleted one day after they are read"

    private func layout(_ content: String, _ modifiers: String = "", width: CGFloat? = nil) throws -> (block: TextBlock, starts: [Int], frame: CGRect) {
        let source = "ZStack { Text(\(content)).font(size: 13)\(modifiers) Image(\"probe\").frame(width: 1, height: 1) }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 260, height: 100), state: [:])
        var found: (block: TextBlock, starts: [Int], frame: CGRect)?
        screen.draw { [unowned screen] _, _, _ in
            found = screen.hit(CGPoint(x: 130, y: 50)) { $0.kind == .text }.map { hit in
                let block = screen.type.block(hit.element, width: width ?? hit.element.frame.width)
                return (block, (0..<block.lines).map { block.start($0) }, hit.element.frame)
            }
            return true
        }
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: shot) }
        XCTAssertTrue(try Desktop.run(screen, Options(["balance.loom", "--shot", shot.path])))
        return try XCTUnwrap(found)
    }

    func testBalancedLinesAreEvenAndAsFewAsBefore() throws {
        let plain = try layout("\"\(words)\""), even = try layout("\"\(words)\"", ".lineBreak(.balance)")
        XCTAssertEqual(plain.block.lines, 2)
        XCTAssertEqual(even.block.lines, 2)
        XCTAssertLessThan(abs(even.block.widths[0] - even.block.widths[1]), abs(plain.block.widths[0] - plain.block.widths[1]) / 2)
        XCTAssertEqual(even.frame.width, even.block.size.width)
        XCTAssertLessThan(even.frame.width, plain.frame.width)
        XCTAssertFalse(even.block.truncated)
    }

    func testAFractionalWidthIsBalancedToo() throws {
        let even = try layout("\"\(words)\"", ".lineBreak(.balance)")
        for width in stride(from: 250.5, through: 259.5, by: 1) {
            XCTAssertEqual(try layout("\"\(words)\"", ".lineBreak(.balance)", width: width).block.widths, even.block.widths)
        }
        let pictures = "spans: [" + Array(repeating: "[\"image\": \"a\", \"text\": \"*\"]", count: 4).joined(separator: ", ") + "]"
        for width in stride(from: 20.25, through: 40.25, by: 2.5) {
            XCTAssertGreaterThan(try layout(pictures, ".lineBreak(.balance)", width: width).block.lines, 1)
        }
    }

    func testAnIndentedBalancedTextFitsItsOwnSize() throws {
        let even = try layout("\"\(words)\"", ".lineBreak(.balance).firstLineIndent(30)")
        XCTAssertEqual(even.block.lines, 2)
        XCTAssertEqual(even.frame.size, even.block.size)
    }

    func testBalanceKeepsHardBreaksAndSingleLines() throws {
        let broken = try layout("\"a\\n\(words)\"", ".lineBreak(.balance)")
        XCTAssertEqual(broken.starts.prefix(2), [0, 2])
        XCTAssertEqual(broken.block.lines, 3)
        let short = try layout("\"short\""), even = try layout("\"short\"", ".lineBreak(.balance)")
        XCTAssertEqual(even.block.widths, short.block.widths)
    }

    func testALineLimitEndsBalancedTextLikeAnyOther() throws {
        let tail = try layout("\"\(words)\"", ".lineLimit(1)").block, even = try layout("\"\(words)\"", ".lineLimit(1).lineBreak(.balance)").block
        let clipped = try layout("\"\(words)\"", ".lineLimit(1).lineBreak(.clip)").block
        XCTAssertEqual(even.widths, tail.widths)
        XCTAssertNotEqual(clipped.widths, tail.widths)
        XCTAssertEqual([tail, even, clipped].map(\.truncated), [true, true, true])
    }

    func testClippedTextWrapsAsUsual() throws {
        XCTAssertEqual(try layout("\"\(words)\"", ".lineBreak(.clip)").block.widths, try layout("\"\(words)\"").block.widths)
    }
}
