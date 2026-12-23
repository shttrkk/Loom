@testable import LoomDesktop
import LoomCompiler
import XCTest

final class GradientDirectionTests: XCTestCase {
    private let rect = CGRect(x: 12, y: -7, width: 90, height: 50)

    private func shaped(_ all: Double, tl: Double? = nil) -> Radii {
        var radii = Radii(all)
        radii.tl = tl ?? all
        return radii
    }

    private func place(_ point: CGPoint, _ gradient: Gradient, in area: CGRect) -> Double {
        let angle = (gradient.angle - 90) * .pi / 180, ux = cos(angle), uy = sin(angle)
        let reach = abs(ux) * Double(area.width) + abs(uy) * Double(area.height)
        let at = 0.5 + (Double(point.x - area.midX) * ux + Double(point.y - area.midY) * uy) / reach
        return (at - gradient.stops[0].at) / (gradient.stops[1].at - gradient.stops[0].at)
    }

    private func shot(_ colors: [String], angle: Double, width: Int = 40, _ transform: String = "") throws -> Data {
        let source = "ZStack { Rect().gradient(colors: \(colors), stops: [0.5, 0.5], angle: \(angle)).frame(width: \(width), height: 40)\(transform) }.frame(width: 100, height: 60)"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 60), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["gradient.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testADrawnGradientFollowsItsShape() throws {
        let colors = ["#ff0000", "#0000ff"], swapped = ["#0000ff", "#ff0000"]
        let plain = try shot(colors, angle: 0), reversed = try shot(swapped, angle: 0)
        XCTAssertNotEqual(plain, reversed)
        XCTAssertEqual(try shot(colors, angle: 0, ".scale(x: -1, y: 1)"), reversed)
        XCTAssertEqual(try shot(colors, angle: 0, ".rotation(180)"), reversed)
        XCTAssertEqual(try shot(colors, angle: 0, ".rotation(90)"), try shot(colors, angle: 90))
        let steep = atan2(4.0, 1) * 180 / .pi
        XCTAssertEqual(try shot(colors, angle: 45, ".scale(x: 2, y: 1)"), try shot(colors, angle: steep, width: 80))
    }

    func testEveryPointKeepsItsColorWhenTheShapeIsTurned() {
        let transforms: [Affine] = [.rotation(0.5), .rotation(-2.4), .rotation(.pi), .scale(-1, 1), .scale(1.5, -0.5), Affine(a: 1.7, b: -0.3, c: 0.6, d: -0.9, tx: 40, ty: 8)]
        let points = [CGPoint(x: 12, y: -7), CGPoint(x: 102, y: 43), CGPoint(x: 30, y: 40), CGPoint(x: 57, y: 18), CGPoint(x: 99, y: -2)]
        for transform in transforms {
            for radii in [shaped(0), shaped(25), shaped(4, tl: 25)] {
                for angle in stride(from: -90.0, through: 270, by: 30) {
                    let gradient = Gradient(stops: [(-0.2, .clear), (0.9, .clear)], angle: angle)
                    let turned = Canvas(t: transform).turned(gradient, rect, radii), area = transform.bounds(rect, radii)
                    for point in points {
                        XCTAssertEqual(place(transform.apply(point), turned, in: area), place(point, gradient, in: rect), accuracy: 1e-9, "\(transform) \(angle) \(point)")
                    }
                }
            }
        }
    }

    func testAMirroredShapeRunsTheOtherWay() {
        let turned = Canvas(t: .scale(-1, 1)).turned(Gradient(stops: [(0, .clear), (1, .clear)], angle: 90), rect, Radii())
        XCTAssertEqual(turned.angle.truncatingRemainder(dividingBy: 360), 270, accuracy: 1e-9)
        XCTAssertEqual(turned.stops.map(\.at), [0, 1])
    }

    func testRoundCornersShrinkTheBoundsOfATurnedShape() {
        let circle = CGRect(x: 10, y: 20, width: 40, height: 40)
        for angle in [0.0, 0.4, 0.785, 2.1] {
            let turn = Affine.rotation(angle), area = turn.bounds(circle, Radii(20)), middle = turn.apply(CGPoint(x: 30, y: 40))
            XCTAssertEqual(area.width, 40, accuracy: 1e-9)
            XCTAssertEqual(area.height, 40, accuracy: 1e-9)
            XCTAssertEqual(area.midX, middle.x, accuracy: 1e-9)
            XCTAssertEqual(area.midY, middle.y, accuracy: 1e-9)
            let square = turn.bounds(circle, Radii()), corners = turn.bounds(circle)
            XCTAssertEqual(square.width, corners.width, accuracy: 1e-9)
            XCTAssertEqual(square.minY, corners.minY, accuracy: 1e-9)
        }
    }

    func testAFlattenedShapeKeepsItsGradient() {
        let gradient = Gradient(stops: [(0, .clear), (1, .clear)], angle: 30)
        for transform in [Affine.scale(0, 1), .scale(0, 0), .scale(.infinity, 1), .scale(.nan, 1)] {
            let turned = Canvas(t: transform).turned(gradient, rect, Radii(5))
            XCTAssertEqual(turned.angle, 30)
            XCTAssertEqual(turned.stops.map(\.at), [0, 1])
        }
    }
}
