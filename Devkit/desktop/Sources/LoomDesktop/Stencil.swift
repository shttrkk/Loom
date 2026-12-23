import CLoomHost
import Foundation
import LoomCore

final class Stencil {
    let limit: CGRect
    let scale: CGFloat
    private let corners: [CGPoint]
    private let turn: CGFloat

    static func shape(_ mask: Value, in box: CGRect) -> (rect: CGRect, radius: Double)? {
        let fields = mask.fields
        guard fields?["path"] == nil, fields?["image"] == nil, let name = mask.asString ?? fields?["value"]?.asString, name == "circle" || name == "capsule" else { return nil }
        let side = min(box.width, box.height)
        return (name == "circle" ? CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side) : box, Double(side) / 2)
    }

    static func box(_ kind: NodeKind, _ bounds: CGRect, _ padding: Insets) -> CGRect {
        switch kind {
        case .divider, .image, .spinner, .svg, .media, .segments:
            return CGRect(x: padding.leading, y: padding.top, width: max(0, bounds.width - padding.horizontal), height: max(0, bounds.height - padding.top - padding.bottom))
        default: return bounds
        }
    }

    convenience init(_ rect: CGRect, _ radii: Radii, _ t: Affine, limit: CGRect, scale: CGFloat) {
        let bends = Self.bends(rect, radii), steps = 24
        let points = [bends[2], bends[3], bends[0], bends[1]].enumerated().flatMap { quarter, bend in
            (0...steps).map { step in
                let angle = (Double(quarter) + Double(step) / Double(steps)) * .pi / 2
                return t.apply(CGPoint(x: bend.center.x + bend.radius * CGFloat(cos(angle)), y: bend.center.y + bend.radius * CGFloat(sin(angle))))
            }
        }
        self.init(points, turn: t.a * t.d - t.b * t.c < 0 ? -1 : 1, limit: limit, scale: scale)
    }

    private init(_ points: [CGPoint], turn: CGFloat, limit: CGRect, scale: CGFloat) {
        var last = points.last ?? .zero
        corners = points.filter { point in
            defer { last = point }
            return hypot(point.x - last.x, point.y - last.y) > 0.001
        }
        self.turn = turn
        self.limit = limit
        self.scale = max(scale, 0.1)
    }

    private static func bends(_ rect: CGRect, _ radii: Radii) -> [(center: CGPoint, radius: CGFloat)] {
        let r = radii.clamped(rect.size), tl = CGFloat(r.tl), tr = CGFloat(r.tr), br = CGFloat(r.br), bl = CGFloat(r.bl)
        return [(CGPoint(x: rect.minX + tl, y: rect.minY + tl), tl), (CGPoint(x: rect.maxX - tr, y: rect.minY + tr), tr),
                (CGPoint(x: rect.maxX - br, y: rect.maxY - br), br), (CGPoint(x: rect.minX + bl, y: rect.maxY - bl), bl)]
    }

    var isEmpty: Bool { corners.count < 3 }

    private func edge(_ index: Int) -> (from: CGPoint, to: CGPoint) { (corners[index], corners[index + 1 < corners.count ? index + 1 : 0]) }

    private func side(_ p: CGPoint, _ index: Int) -> CGFloat {
        let (a, b) = edge(index)
        return ((b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)) * turn
    }

    func cut(_ polygon: [CGPoint]) -> [CGPoint] {
        guard !isEmpty else { return [] }
        var polygon = polygon
        for index in corners.indices {
            guard var last = polygon.last else { return [] }
            var before = side(last, index), kept: [CGPoint] = []
            for point in polygon {
                let now = side(point, index)
                if (now >= 0) != (before >= 0) {
                    let k = before / (before - now)
                    kept.append(CGPoint(x: last.x + (point.x - last.x) * k, y: last.y + (point.y - last.y) * k))
                }
                if now >= 0 { kept.append(point) }
                (last, before) = (point, now)
            }
            polygon = kept
        }
        return polygon
    }

    func cut(_ inner: Stencil) -> Stencil { Stencil(cut(inner.corners), turn: inner.turn, limit: inner.limit, scale: inner.scale) }

    func meets(_ rect: CGRect) -> Bool {
        !cut([rect.origin, CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]).isEmpty
    }

    func holds(_ rect: CGRect, _ radii: Radii) -> Bool {
        let bends = Self.bends(rect, radii)
        return !isEmpty && corners.indices.allSatisfy { index in
            let (a, b) = edge(index), length = hypot(b.x - a.x, b.y - a.y)
            return bends.allSatisfy { side($0.center, index) >= ($0.radius - 0.5) * length }
        }
    }

    func bands(_ area: CGRect) -> [CGRect] {
        let area = area.intersection(limit)
        guard area.width > 0, area.height > 0, !isEmpty else { return [] }
        var bands: [CGRect] = [], wide = false
        for row in Int((area.minY * scale).rounded(.down))..<Int((area.maxY * scale).rounded(.up)) {
            let y = (CGFloat(row) + 0.5) / scale
            var left = CGFloat.infinity, right = -CGFloat.infinity
            for index in corners.indices {
                let (a, b) = edge(index)
                guard (a.y <= y) != (b.y <= y) else { continue }
                let x = a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y)
                (left, right) = (min(left, x), max(right, x))
            }
            guard max(left, area.minX) < min(right, area.maxX) else { continue }
            let band = CGRect(x: left, y: CGFloat(row) / scale, width: right - left, height: 1 / scale), covers = left <= area.minX && right >= area.maxX
            if covers, wide, let last = bands.last {
                let left = max(left, last.minX)
                bands[bands.count - 1] = CGRect(x: left, y: last.minY, width: min(right, last.maxX) - left, height: band.maxY - last.minY)
            } else {
                bands.append(band)
            }
            wide = covers
        }
        return bands
    }
}

final class Pen {
    private(set) var contours: [[CGPoint]] = []

    func move(_ p: CGPoint) { contours.append([p]) }

    func line(_ p: CGPoint) {
        guard !contours.isEmpty else { return }
        contours[contours.count - 1].append(p)
    }

    func cubic(_ a: CGPoint, _ b: CGPoint, _ p: CGPoint) {
        guard let from = contours.last?.last else { return }
        for step in 1...16 {
            let t = CGFloat(step) / 16, u = 1 - t
            let k = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
            line(CGPoint(x: from.x * k.0 + a.x * k.1 + b.x * k.2 + p.x * k.3, y: from.y * k.0 + a.y * k.1 + b.y * k.2 + p.y * k.3))
        }
    }

    func close() {
        if let start = contours.last?.first { contours.append([start]) }
    }
}

extension Canvas {
    func masked(_ shape: (rect: CGRect, radius: Double), limit: CGRect, scale: Double, _ body: (Canvas) -> Void) {
        let radii = Radii(shape.radius)
        var made = Stencil(shape.rect, radii, t, limit: limit, scale: CGFloat(scale)), inner = self
        if let stencil {
            made = stencil.cut(made)
        } else if let clip, !clip.radii.isZero {
            made = Stencil(clip.rect, clip.radii, Affine(), limit: limit, scale: CGFloat(scale)).cut(made)
        }
        guard !made.isEmpty else { return }
        inner.stencil = nil
        inner.clipping(shape.rect, abs(t.b) < 1e-9 && abs(t.c) < 1e-9 ? radii : Radii()) { clipped in
            var clipped = clipped
            clipped.stencil = made
            body(clipped)
        }
    }

    @discardableResult
    func cut(_ draw: (Canvas) -> Void) -> CGRect? {
        guard let stencil else {
            draw(self)
            return nil
        }
        let contours = traced(draw).filter { $0.count > 2 }.map(stencil.cut)
        for contour in contours {
            guard let start = contour.first else { continue }
            loom_path_move(Float(start.x), Float(start.y))
            for p in contour.dropFirst() { loom_path_line(Float(p.x), Float(p.y)) }
            loom_path_close()
        }
        return Self.box(contours)
    }

    func within(_ area: @autoclosure () -> CGRect, _ radii: Radii = Radii(), _ draw: (Canvas) -> Void) {
        guard let stencil else { return draw(self) }
        let area = area()
        var plain = self
        plain.stencil = nil
        if stencil.holds(area, radii) { return draw(plain) }
        for band in stencil.bands(area) {
            loom_clip_push(Float(band.minX), Float(band.minY), Float(band.width), Float(band.height))
            draw(plain)
            loom_clip_pop()
        }
    }

    func fill(_ rect: CGRect, _ radii: Radii, _ ink: Ink?, _ gradient: Gradient?, _ border: Double, _ borderInk: Ink, inside stencil: Stencil) {
        let own = t.isStraight ? radii.map { $0 * t.magnitude } : Radii()
        if border > 0, !stencil.holds(t.bounds(rect), own) {
            fill(rect, radii, ink, gradient: gradient)
            let hole = rect.insetBy(dx: CGFloat(border), dy: CGFloat(border))
            loom_path_begin()
            cut {
                $0.outline(rect, radii)
                if !hole.isNull { $0.outline(hole, radii.map { max(0, $0 - border) }) }
            }
            return loom_path_fill(borderInk.faded(alpha).packed, true)
        }
        let (r, c) = shaped(rect, radii), whole = t.area(rect)
        if gradient != nil, r.width + 0.5 < whole.width || r.height + 0.5 < whole.height {
            var open = self
            open.clip = nil
            return open.within(whole.rect, own) { $0.fill(rect, radii, ink, gradient: gradient, border: border, borderInk: borderInk) }
        }
        guard gradient == nil, !stencil.holds(r.rect, t.isStraight ? c : Radii()) else {
            return within(r.rect, t.isStraight ? c : Radii()) { $0.fill(rect, radii, ink, gradient: gradient, border: border, borderInk: borderInk) }
        }
        guard let ink else { return }
        loom_path_begin()
        cut { $0.outline(rect, radii) }
        loom_path_fill(ink.faded(alpha).packed, false)
    }

    func reach(_ width: Double, _ draw: (Canvas) -> Void) -> CGRect {
        Self.box(traced(draw)).insetBy(dx: CGFloat(-2 * width), dy: CGFloat(-2 * width))
    }

    func reach(_ block: TextBlock, _ line: Int, _ x: Double, _ y: Double) -> CGRect {
        let tall = block.ascent + block.descent, spare = tall / 4
        return t.bounds(CGRect(x: x - spare, y: y + block.baselines[line] - block.ascent - spare, width: block.widths[line] + 2 * spare, height: tall + 2 * spare))
    }

    private static func box(_ contours: [[CGPoint]]) -> CGRect {
        let points = contours.joined()
        guard let first = points.first else { return .null }
        var low = first, high = first
        for p in points {
            low = CGPoint(x: min(low.x, p.x), y: min(low.y, p.y))
            high = CGPoint(x: max(high.x, p.x), y: max(high.y, p.y))
        }
        return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
    }

    func close() {
        if let pen { pen.close() } else { loom_path_close() }
    }

    private func traced(_ draw: (Canvas) -> Void) -> [[CGPoint]] {
        let pen = Pen()
        var inner = self
        inner.pen = pen
        draw(inner)
        return pen.contours
    }
}
