@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class MaskTests: XCTestCase {
    private func shot(_ views: [String]) throws -> Data {
        let rows = stride(from: 0, to: views.count, by: 4).map { "HStack(spacing: 0) { \(views[$0..<min($0 + 4, views.count)].joined(separator: "\n")) }" }
        let size = CGSize(width: 360, height: 60 * rows.count)
        let document = try LoomCompiler.compile("VStack(spacing: 0, alignment: .leading) { \(rows.joined(separator: "\n")) }.frame(width: \(size.width), height: \(size.height))")
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["mask.loom", "--shot", file.path, "--scale", "2"])))
        return try Data(contentsOf: file)
    }

    private func stencil(_ rect: CGRect, _ radius: Double, _ t: Affine = Affine(), limit: CGRect = CGRect(x: -500, y: -500, width: 1000, height: 1000), scale: CGFloat = 1) -> Stencil {
        Stencil(rect, Radii(radius), t, limit: limit, scale: scale)
    }

    func testCircleIsCenteredAndCapsuleFillsTheView() throws {
        let circle = try XCTUnwrap(Stencil.shape("circle", in: CGRect(x: 0, y: 0, width: 60, height: 40)))
        XCTAssertEqual(circle.rect, CGRect(x: 10, y: 0, width: 40, height: 40))
        XCTAssertEqual(circle.radius, 20)
        let capsule = try XCTUnwrap(Stencil.shape(["value": "capsule"], in: CGRect(x: 5, y: 0, width: 60, height: 40)))
        XCTAssertEqual(capsule.rect, CGRect(x: 5, y: 0, width: 60, height: 40))
        XCTAssertEqual(capsule.radius, 20)
        for other: Value in ["", "shimmer", ["value": "circle", "path": "M0 0"], ["value": "circle", "image": "star"]] {
            XCTAssertNil(Stencil.shape(other, in: CGRect(x: 0, y: 0, width: 60, height: 40)))
        }
    }

    func testPicturesAreMaskedInsideTheirPadding() {
        let bounds = CGRect(x: 0, y: 0, width: 80, height: 60), padding = Insets(top: 10, leading: 20, bottom: 6, trailing: 4)
        XCTAssertEqual(Stencil.box(.image, bounds, padding), CGRect(x: 20, y: 10, width: 56, height: 44))
        XCTAssertEqual(Stencil.box(.image, CGRect(x: 0, y: 0, width: 10, height: 10), padding).size, .zero)
        XCTAssertEqual(Stencil.box(.zstack, bounds, padding), bounds)
    }

    func testCuttingKeepsWhatIsInside() {
        let stencil = stencil(CGRect(x: 0, y: 0, width: 40, height: 40), 20)
        let square = stencil.cut([CGPoint(x: -10, y: -10), CGPoint(x: 50, y: -10), CGPoint(x: 50, y: 50), CGPoint(x: -10, y: 50)])
        XCTAssertGreaterThan(square.count, 90)
        for p in square { XCTAssertEqual(hypot(p.x - 20, p.y - 20), 20, accuracy: 0.02) }
        let inside = [CGPoint(x: 15, y: 15), CGPoint(x: 25, y: 15), CGPoint(x: 20, y: 25)]
        XCTAssertEqual(stencil.cut(inside), inside)
        XCTAssertEqual(stencil.cut(inside.map { CGPoint(x: $0.x + 100, y: $0.y) }), [])
        XCTAssertEqual(stencil.cut([]), [])
    }

    func testRotatedShapesKeepTheirSize() {
        func area(_ points: [CGPoint]) -> CGFloat {
            abs(zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2
        }
        let box = [CGPoint(x: -100, y: -100), CGPoint(x: 100, y: -100), CGPoint(x: 100, y: 100), CGPoint(x: -100, y: 100)]
        for (width, height) in [(40, 40), (70, 30), (30, 70), (33.3, 33.3)] as [(CGFloat, CGFloat)] {
            let side = min(width, height), whole = .pi * side * side / 4 + side * abs(width - height)
            for angle in stride(from: 0, to: 360, by: 7) {
                let stencil = stencil(CGRect(x: 0, y: 0, width: width, height: height), Double(side) / 2, .rotation(Double(angle) * .pi / 180))
                XCTAssertEqual(area(stencil.cut(box)), whole, accuracy: 2, "\(width) x \(height) at \(angle)")
            }
        }
    }

    func testOnlyRectsInsideTheShapeStayRects() {
        let rect = CGRect(x: 0, y: 0, width: 40, height: 40)
        for t in [Affine(), Affine(a: -1, tx: 40)] {
            let stencil = stencil(rect, 20, t)
            XCTAssertTrue(stencil.holds(rect, Radii(20)))
            XCTAssertTrue(stencil.holds(rect.insetBy(dx: 8, dy: 8), Radii()))
            XCTAssertFalse(stencil.holds(rect, Radii(10)))
            XCTAssertFalse(stencil.holds(CGRect(x: 0, y: 0, width: 10, height: 10), Radii(20)))
            XCTAssertFalse(stencil.holds(rect.offsetBy(dx: 100, dy: 0), Radii(20)))
        }
    }

    func testBandsFollowTheShapePixelByPixel() {
        let circle = stencil(CGRect(x: 0, y: 0, width: 40, height: 40), 20, scale: 2)
        let bands = circle.bands(CGRect(x: -10, y: -10, width: 60, height: 60))
        XCTAssertEqual(bands.count, 80)
        for (row, band) in bands.enumerated() {
            let y = (Double(row) + 0.5) / 2, half = (400 - (y - 20) * (y - 20)).squareRoot()
            XCTAssertEqual(Double(band.minY), Double(row) / 2)
            XCTAssertEqual(Double(band.minX), 20 - half, accuracy: 0.1)
            XCTAssertEqual(Double(band.maxX), 20 + half, accuracy: 0.1)
        }
        let label = circle.bands(CGRect(x: 10, y: 0, width: 20, height: 40))
        XCTAssertEqual(label.count, 11)
        XCTAssertEqual(label[5].minY, 2.5)
        XCTAssertEqual(label[5].maxY, 37.5)
        XCTAssertLessThanOrEqual(label[5].minX, 10)
        XCTAssertGreaterThanOrEqual(label[5].maxX, 30)
        let huge = stencil(CGRect(x: -1e9, y: -1e9, width: 2e9, height: 2e9), 1e9, limit: CGRect(x: 0, y: 0, width: 100, height: 100))
        let window = huge.bands(CGRect(x: -1e12, y: -1e12, width: 2e12, height: 2e12))
        XCTAssertEqual(window.count, 1)
        XCTAssertEqual(window.first?.contains(CGRect(x: 0, y: 0, width: 100, height: 100)), true)
        XCTAssertTrue(circle.bands(.null).isEmpty)
        XCTAssertTrue(circle.bands(CGRect(x: 50, y: 0, width: 10, height: 10)).isEmpty)
    }

    func testHiddenAnimationsRequestNoFrames() throws {
        let images = try Images(icons: nil, media: nil), type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: images)
        let blob = "ZStack { VoiceBlob(level: 0.5, animated: true).frame(width: 40, height: 40) }.frame(width: 40, height: 40).mask(\"circle\")", spinner = "Spinner().frame(width: 8, height: 8)", shader = "MetalView(\"blob\", \"red\", [7], animated: true).frame(width: 8, height: 8)"
        for (view, side, offset, moves) in [(blob, 40, 10, true), (blob, 40, 30, false), (spinner, 100, 0, true), (spinner, 100, 44, false), (shader, 100, 0, true), (shader, 100, 44, false)] {
            let source = "ZStack { \(view).offset(x: \(offset), y: \(offset)) }.frame(width: \(side), height: \(side)).mask(\"circle\")"
            let session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type), painter = Painter(type: type, images: images)
            let size = CGSize(width: 200, height: 200)
            XCTAssertEqual(painter.paint(session.layout(in: size), size: size, background: .clear) != nil, moves, "\(view) at \(offset)")
        }
    }

    func testMasksLookLikeRoundedCorners() throws {
        func rect(_ width: Int, _ height: Int, _ modifier: String) -> String { "Rect.fill(\"#2481CC\").frame(width: \(width), height: \(height))\(modifier)" }
        func picture(_ views: [String]) throws -> Data { try shot(views.map { "ZStack { \($0) }.frame(width: 90, height: 60)" }) }
        let empty = "ZStack { \(rect(40, 40, "")) }.frame(width: 0, height: 40)"
        let masked = try picture([rect(40, 40, ".mask(\"circle\")"), rect(80, 40, ".mask(\"capsule\")"), rect(80, 40, ".mask(\"circle\")"), rect(80, 40, ".mask(\"\")"), "\(empty).mask(\"circle\")"])
        XCTAssertEqual(masked, try picture([rect(40, 40, ".cornerRadius(20)"), rect(80, 40, ".cornerRadius(20)"), rect(40, 40, ".cornerRadius(20)"), rect(80, 40, ""), ""]))
    }

    func testMaskedContentEndsAtTheShapeAndStaysWholeInside() throws {
        let fill = ".fill(\"#C6455B\")", circle = ".frame(width: 40, height: 40).mask(\"circle\")"
        let views = [
            "Path(\"M0 0L40 0L0 40Z\")\(fill).frame(width: 40, height: 40)",
            "Rect\(fill).frame(width: 26, height: 40).offset(x: -7)",
            "Rect\(fill).frame(width: 36, height: 36).rotation(30)",
            "Rect.border(\"#C6455B\", width: 3).frame(width: 40, height: 40)",
            "Rect\(fill).frame(width: 30, height: 30).shadow(12)",
            "Rect.gradient(colors: [\"clear\", \"#C6455B\", \"clear\"]).frame(width: 36, height: 36)",
            "Text(\"Masked\").font(size: 24).color(\"#C6455B\")",
            "Path(\"M0 0L40 40\").border(\"#C6455B\", width: 6).frame(width: 40, height: 40)",
        ].map { "ZStack { \($0) }.frame(width: 40, height: 40)" }
        let nested = "ZStack { ZStack { Rect\(fill).frame(width: 40, height: 40) }\(circle).offset(x: 20) }"
        let clipped = "ZStack { ZStack { Rect\(fill).frame(width: 40, height: 40).scale(2).mask(\"circle\") }.frame(width: 40, height: 40).cornerRadius(20).clip() }"
        let inside = "Circle.fill(\"#000000\").frame(width: 42, height: 42)"
        let outside = "Path(\"M0 0H60V60H0ZM11 30a19 19 0 1 0 38 0a19 19 0 1 0 -38 0Z\").fillRule(\"evenOdd\").fill(\"#000000\").frame(width: 60, height: 60)"
        func cells(_ views: [String], _ mask: String, _ cover: String) -> [String] { views.map { "ZStack { \($0)\(mask); \(cover) }.frame(width: 60, height: 60)" } }
        let all = views + [nested, clipped]
        let hidden = cells(all, circle, inside) + cells(all, "\(circle).rotation(20)", inside) + cells([nested], circle, "\(inside).offset(x: 20)")
        let wide = ["Rect.border(\"#C6455B\", width: 3).cornerRadius(20).frame(width: 56, height: 40)", "Rect.gradient(colors: [\"#C6455B\", \"#2481CC\"], angle: 90).frame(width: 56, height: 40)"]
        let whole = cells(views, circle, outside) + cells(views, "\(circle).rotation(20)", outside) + cells(wide, ".mask(\"circle\")", outside)
        let bare = cells(Array(repeating: "", count: 2 * all.count), "", inside) + cells([""], "", "\(inside).offset(x: 20)")
        XCTAssertEqual(try shot(hidden), try shot(bare))
        XCTAssertEqual(try shot(whole), try shot(cells(views, "", outside) + cells(views, ".rotation(20)", outside) + cells(wide, "", outside)))
    }
}
