import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

final class RowPinPlanTests: XCTestCase {
    private func rows(_ heights: [CGFloat], origin: CGFloat = 0) -> LoomPinRows {
        var offsets: [CGFloat] = [], y: CGFloat = 0
        for height in heights { offsets.append(y); y += height }
        let indices = Dictionary(uniqueKeysWithValues: heights.indices.map { (Value.int($0), $0) })
        return LoomPinRows(offsets: offsets, heights: heights, origin: origin, indices: indices)
    }

    private func spec(_ fields: [String: Value]) throws -> LoomRowPinSpec {
        try XCTUnwrap(LoomRowPinSpec(.record(LoomRecord(fields))))
    }

    func testASpecNeedsAFirstRowAndSpansOneRowWithoutALastOne() throws {
        XCTAssertNil(LoomRowPinSpec(.null))
        XCTAssertNil(LoomRowPinSpec(.record(["to": .int(3)])))
        let one = try spec(["from": .int(2)])
        XCTAssertEqual(one.reach, .row(.int(2)))
        XCTAssertEqual(one.edge, .top)
        let pin = try XCTUnwrap(one.pin(in: rows([10, 20, 30, 40], origin: 5), height: 8, viewport: 100))
        XCTAssertEqual(pin, LoomSpanPin(start: 35, end: 65, height: 8, line: 0))
        XCTAssertNil(try spec(["from": .int(9)]).pin(in: rows([10]), height: 8, viewport: 100))
    }

    func testASectionEndsWhereTheNextOneBeginsOrWithTheList() throws {
        let list = rows([10, 20, 30, 40], origin: 5)
        XCTAssertEqual(try spec(["from": .int(0), "until": .int(2)]).pin(in: list, height: 8, viewport: 100)?.end, 35)
        XCTAssertEqual(try spec(["from": .int(2), "until": .null]).pin(in: list, height: 8, viewport: 100)?.end, 105)
        XCTAssertNil(try spec(["from": .int(2), "until": .int(1)]).pin(in: list, height: 8, viewport: 100))
        XCTAssertNil(try spec(["from": .int(2), "until": .int(7)]).pin(in: list, height: 8, viewport: 100))
        XCTAssertNil(try spec(["from": .int(2), "to": .int(1)]).pin(in: list, height: 8, viewport: 100))
    }

}
