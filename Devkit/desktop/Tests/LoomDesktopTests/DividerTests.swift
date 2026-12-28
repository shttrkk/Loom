@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class DividerTests: XCTestCase {
    private func picture(_ view: String, size: CGSize = CGSize(width: 40, height: 40), scale: Double) throws -> TestPNG.Picture {
        let source = "ZStack(alignment: .topLeading) { \(view) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(\"#ffffff\")"
        return try XCTUnwrap(TestPNG.decode(try pictureData(source, size, ["--scale", "\(scale)"])))
    }

    private func inked(_ picture: TestPNG.Picture, across: Bool) -> [Int] {
        let middle = (across ? picture.height : picture.width) / 2
        return (0..<(across ? picture.width : picture.height)).filter { (across ? picture.rgb($0, middle) : picture.rgb(middle, $0)).g < 250 }
    }

    private let line = "Divider().foreground(\"#ff0000\")"

    func testALineFillsItsSlotButAThinOneIsOnePixel() throws {
        for scale in [1, 2, 3] {
            let column = try picture("VStack(spacing: 0) { Spacer().frame(height: 10) \(line) }.fillWidth()", scale: Double(scale))
            XCTAssertEqual(inked(column, across: false), Array(10 * scale..<11 * scale), "\(scale)")
            let row = try picture("HStack(spacing: 0) { Spacer().frame(width: 10) \(line) }.fillHeight()", scale: Double(scale))
            XCTAssertEqual(inked(row, across: true), Array(10 * scale..<11 * scale), "\(scale)")
        }
        let lines: [(height: Double, scale: Double, count: Int)] = [(0.5, 2, 1), (0.25, 2, 1), (0.33, 3, 1), (0.5, 1, 1), (0.5, 1.5, 1), (3, 2, 6), (2, 1, 2)]
        for (height, scale, count) in lines {
            let shot = try picture("VStack(spacing: 0) { Spacer().frame(height: 10) \(line).frame(height: \(height)) }.fillWidth()", scale: scale)
            let first = Int(10 * scale)
            XCTAssertEqual(inked(shot, across: false), Array(first..<first + count), "\(height) at \(scale)")
        }
    }

    func testAHairlineInAScrollingRowIsUpright() throws {
        let shot = try picture("ScrollView(.horizontal, spacing: 0) { Spacer().frame(width: 10, height: 40) \(line).frame(width: 0.2, height: 40) }.frame(width: 40, height: 40)", scale: 2)
        XCTAssertEqual(inked(shot, across: true), [20])
        XCTAssertEqual(shot.rgb(20, 40).g, 0)
    }

    private func runs(_ pixels: [Int]) -> [Range<Int>] {
        pixels.reduce(into: []) { out, p in
            if let last = out.last, last.upperBound == p { out[out.count - 1] = last.lowerBound ..< p + 1 } else { out.append(p ..< p + 1) }
        }
    }

    func testRowsAndVerticalDividersHaveEvenPixelWidthAcrossScales() throws {
        let was = RustHostedPage.isOn
        defer { RustHostedPage.isOn = was }
        let rows = "VStack(spacing: 0) { " + (0..<5).map { _ in "Rect().fill(\"#ffffff\").frame(width: 40, height: 41).border(\"#ff0000\", bottom: 1)" }.joined(separator: " ") + " }"
        let corner = "Rect().fill(\"#ffffff\").frame(width: 30, height: 30).cornerRadius(9).clip().border(\"#ff0000\", top: 1, leading: 1).margin(leading: 5, top: 5)"
        for (scale, expected) in [(1, 1), (1.25, 1), (1.5, 1), (1.75, 2), (2, 2)] as [(Double, Int)] {
            var shots: [[Int]] = []
            for rust in [false, true] {
                RustHostedPage.isOn = rust
                let rowPixels = inked(try picture(rows, size: CGSize(width: 40, height: 205), scale: scale), across: false)
                shots.append(rowPixels)
                let bands = runs(rowPixels)
                XCTAssertEqual(bands.map(\.count), Array(repeating: expected, count: 5), "rows \(scale) rust=\(rust)")
                if scale == 1 { XCTAssertEqual(bands, [40..<41, 81..<82, 122..<123, 163..<164, 204..<205]) }
                if scale == 2 { XCTAssertEqual(bands, [80..<82, 162..<164, 244..<246, 326..<328, 408..<410]) }
                for x in 10...13 {
                    for (kind, view) in [("HStack", "HStack(spacing: 0) { Spacer().frame(width: \(x)) \(line) }.fillHeight()"), ("ZStack", "\(line).frame(width: 1).fillHeight().margin(leading: \(x))")] {
                        let got = runs(inked(try picture(view, scale: scale), across: true))
                        XCTAssertEqual(got.map(\.count), [expected], "\(kind) x=\(x) \(scale) rust=\(rust)")
                        if scale == 1 { XCTAssertEqual(got, [x ..< x + 1]) }
                        if scale == 2 { XCTAssertEqual(got, [2 * x ..< 2 * x + 2]) }
                    }
                }
                let box = try picture(corner, scale: scale), top = runs(inked(box, across: false)), left = runs(inked(box, across: true))
                XCTAssertEqual([top.map(\.count), left.map(\.count)], [[expected], [expected]], "corner \(scale) rust=\(rust)")
                let low = Int((5 * scale).rounded(.down)), high = Int((35 * scale).rounded(.up))
                XCTAssertTrue(top[0].lowerBound >= low && left[0].lowerBound >= low && top[0].upperBound <= high && left[0].upperBound <= high, "bounds \(scale)")
                for i in 0..<low { XCTAssertEqual([box.rgb(i, box.height / 2).g, box.rgb(box.width / 2, i).g], [255, 255]) }
            }
            XCTAssertEqual(shots[0], shots[1], "swift matches rust at \(scale)")
        }
    }
}
