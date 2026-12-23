import Foundation
import LoomCore

enum Reach {
    static let margin = 60.0
    private static let unlisted = 20.0

    static func around(_ size: CGSize) -> Area { Area(CGRect(origin: .zero, size: size)).grown(by: margin) }

    static func clips(_ e: Element) -> Bool {
        let s = e.style
        return (s.clip || e.kind.isScroll) && s.shadow == 0 && s.pathData.isEmpty
    }

    static func holds(_ e: Element) -> Bool {
        if e.touched || e.cullPlain == 0 { _ = survey(e) }
        return e.cullPlain == 1
    }

    private static func survey(_ e: Element) -> Area {
        let area = drawn(e)
        e.touched = false
        e.cullPlain = around(e.frame.size).contains(area) ? 1 : 2
        return area
    }

    private static func drawn(_ e: Element) -> Area {
        let s = e.style
        if s.hidden || s.maskContent { return .nowhere }
        var area = Area.nowhere
        if !e.kind.isTransparent {
            area = Area(CGRect(origin: .zero, size: e.frame.size)).grown(by: spill(s))
            if clips(e) { return area }
            if e.kind.isScroll { return .everywhere }
        }
        let chooses = Painter.chooses(e)
        for child in e.children where !chooses || e.hostsChosenAlternative(child) {
            if area.width == .infinity { break }
            area = area.joined(placed(child, survey(child)))
        }
        return area
    }

    private static func placed(_ e: Element, _ area: Area) -> Area {
        guard !e.kind.isTransparent, area.width.isFinite else { return area }
        let pose = Painter.pose(e)
        return pose.isEven ? pose.area(area) : .everywhere
    }

    private static func spill(_ s: ElementStyle) -> Double {
        guard s.pathData.isEmpty else { return .infinity }
        let sides = s.borderSides.fields?.values.reduce(unlisted) { max($0, $1.asDouble ?? 0) } ?? unlisted
        guard case let .record(shadow) = s.shadowStyle else { return max(sides, Double(s.shadow) * 10 / 3) }
        let radius = shadow["radius"]?.asDouble ?? 6
        return max(sides, max(0, radius) * 3 + max(abs(shadow["x"]?.asDouble ?? 0), abs(shadow["y"]?.asDouble ?? radius / 3)))
    }
}
