import Foundation
import LoomCore

struct Turn: Equatable {
    var x, y, scaleX, scaleY, angle: Double
    let anchor: CGPoint

    init(_ s: ElementStyle) {
        (x, y) = (Double(s.offsetX), Double(s.offsetY))
        (scaleX, scaleY) = (Double(s.scale * s.scaleX) * (s.flipsForRightToLeft ? -1 : 1), Double(s.scale * s.scaleY))
        angle = Double(s.rotation)
        anchor = s.transformAnchor
    }

    func pose(_ rect: CGRect) -> Affine {
        let frame = Affine.translation(Double(rect.minX), Double(rect.minY))
        guard scaleX != 1 || scaleY != 1 || angle != 0 || x != 0 || y != 0 else { return frame }
        let left = Double(rect.width * anchor.x), top = Double(rect.height * anchor.y)
        return Affine.translation(-left, -top).then(.rotation(angle * .pi / 180)).then(.scale(scaleX, scaleY)).then(.translation(left + x, top + y)).then(frame)
    }
}

struct Appearance: Equatable {
    var center: CGPoint
    var size: CGSize
    var turn: Turn
    var opacity: Double
    var radii: Radii
    var fill: Ink
    var line: Ink
    var border: Double
    var slide = 0.0

    init(_ e: Element, _ palette: Palette) {
        let s = e.style
        center = CGPoint(x: e.frame.midX, y: e.frame.midY)
        size = e.frame.size
        turn = Turn(s)
        opacity = Double(s.opacity)
        radii = e.kind == .circle ? Radii(Double(min(size.width, size.height) / 2)) : Radii(s, size)
        fill = Painter.fill(e, palette) ?? .clear
        line = palette.ink(s.borderColor, "separator")
        border = e.kind == .segments ? 0 : Double(s.borderWidth)
    }

    var ink: Ink? { fill.a > 0 ? fill : nil }

    var pose: Affine { turn.pose(CGRect(origin: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), size: size)) }
}

private protocol Tweened: Equatable {
    func toward(_ end: Self, _ k: Double) -> Self
}

extension Double: Tweened {
    fileprivate func toward(_ end: Double, _ k: Double) -> Double { self + (end - self) * k }
}

extension CGPoint: Tweened {
    fileprivate func toward(_ end: CGPoint, _ k: Double) -> CGPoint { CGPoint(x: Double(x).toward(Double(end.x), k), y: Double(y).toward(Double(end.y), k)) }
    fileprivate func moved(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: self.x + x, y: self.y + y) }
}

extension CGSize: Tweened {
    fileprivate func toward(_ end: CGSize, _ k: Double) -> CGSize { CGSize(width: Double(width).toward(Double(end.width), k), height: Double(height).toward(Double(end.height), k)) }
}

extension Radii: Tweened {
    fileprivate func toward(_ end: Radii, _ k: Double) -> Radii {
        var r = Radii()
        (r.tl, r.tr, r.br, r.bl) = (tl.toward(end.tl, k), tr.toward(end.tr, k), br.toward(end.br, k), bl.toward(end.bl, k))
        return r
    }
}

extension Ink: Tweened {
    fileprivate func toward(_ end: Ink, _ k: Double) -> Ink {
        let alpha = a.toward(end.a, k)
        guard alpha > 0 else { return .clear }
        func channel(_ from: Double, _ to: Double) -> Double { (from * a).toward(to * end.a, k) / alpha }
        return Ink(channel(r, end.r), channel(g, end.g), channel(b, end.b), alpha)
    }
}

extension Turn: Tweened {
    fileprivate func toward(_ end: Turn, _ k: Double) -> Turn {
        var turn = end
        (turn.x, turn.y) = (x.toward(end.x, k), y.toward(end.y, k))
        (turn.scaleX, turn.scaleY) = (scaleX.toward(end.scaleX, k), scaleY.toward(end.scaleY, k))
        turn.angle = angle + (end.angle - angle).remainder(dividingBy: 360) * k
        return turn
    }
}

final class Motion {
    private struct Property {
        static let all = [Property(\.center), Property(\.size), Property(\.turn), Property(\.opacity), Property(\.radii), Property(\.border), Property(\.slide),
                          Property(\.fill, colors: true), Property(\.line, colors: true)]

        let colors: Bool
        let differs: (Appearance, Appearance) -> Bool
        let move: (inout Appearance, Appearance, Double) -> Void

        init<V: Tweened>(_ path: WritableKeyPath<Appearance, V>, colors: Bool = false) {
            self.colors = colors
            differs = { $0[keyPath: path] != $1[keyPath: path] }
            move = { $0[keyPath: path] = $1[keyPath: path].toward($0[keyPath: path], $2) }
        }
    }

    private struct Tween {
        let start: Double
        let curve: LoomCurve
        var end: Double { start + curve.delay + curve.duration }
    }

    private struct Track {
        let element: Element
        var from: Appearance
        var tweens = [Tween?](repeating: nil, count: Property.all.count)

        func lasts(_ time: Double, in root: Element) -> Bool {
            guard element.rendered, tweens.contains(where: { $0.map { time < $0.end } == true }) else { return false }
            var top = element
            while let parent = top.parent {
                guard Painter.shows(top, in: parent) else { return false }
                top = parent
            }
            return top === root
        }
    }

    private struct Before {
        let element: Element
        let rest: Appearance
        let shown: Appearance
        let offset: CGPoint
        let scroll: Int?
    }

    enum Pass { case update, geometry, appearance }

    private static let longest = 600.0
    var tracking = false
    private var held = false
    private var everywhere = false
    private var nodes = Set<Int32>()
    private var tracks: [ObjectIdentifier: Track] = [:]
    private var shared: LoomCurve?
    private var size: CGSize?
    private var time = 0.0

    func study(_ document: Document) {
        func animates(_ ops: [ActionOp]) -> Bool {
            ops.contains {
                switch $0 {
                case .animate: return true
                case let .ifElse(_, then, otherwise): return animates(then) || animates(otherwise)
                case let .timer(_, _, _, _, ops): return animates(ops)
                default: return false
                }
            }
        }
        if document.actions.contains(where: { animates($0.ops) }) { expect() }
        for (i, node) in document.nodes.enumerated() where node.props.contains(where: { $0.key == .animation || $0.key == .colorAnimation }) { nodes.insert(Int32(i)) }
    }

    func expect() { everywhere = true }

    var resting: Bool { tracks.isEmpty }

    func finish() -> Bool {
        defer { tracks = [:] }
        return !resting
    }

    func endSlide(_ e: Element, _ palette: Palette) -> CGFloat {
        let slide = shown(e, palette)?.slide ?? 0
        tracks[ObjectIdentifier(e)]?.from.slide = 0
        return CGFloat(slide)
    }

    var wake: Double? {
        guard !resting else { return nil }
        let running = tracks.values.flatMap(\.tweens).compactMap { $0 }.filter { time < $0.end }
        return running.map { max(1.0 / 60, $0.start + $0.curve.delay - time) }.min()
    }

    func layout(_ session: LoomLayoutSession, in size: CGSize, at time: Double, _ palette: Palette, _ pass: Pass = .update) -> Element {
        self.time = time
        if pass != .geometry { (shared, held, tracking) = (nil, tracking || size != self.size, false) }
        self.size = size
        defer { if !resting { tracks = tracks.filter { $0.value.lasts(time, in: session.runtime.root) } } }
        guard everywhere || !nodes.isEmpty, !held, session.runtime.hasPendingChanges else { return session.layout(in: size) }
        var before: [Before] = []
        record(session.runtime.root, in: nil, pass, palette, &before)
        let update = session.runtime.flush()
        let root = session.layout(in: size)
        if update.animation > 0 { shared = update.animationCurve ?? LoomCurve(kind: .timing("easeOut"), duration: update.animation, delay: 0) }
        if shared != nil || !nodes.isEmpty || !resting { follow(before, to: root, palette) }
        return root
    }

    private func record(_ e: Element, in scroll: Int?, _ pass: Pass, _ palette: Palette, _ before: inout [Before]) {
        var scroll = scroll
        if pass != .geometry { e.rendered = true }
        if !e.kind.isTransparent, e.rendered, everywhere || e.kind.isScroll || nodes.contains(e.node) {
            let rest = Appearance(e, palette)
            before.append(Before(element: e, rest: rest, shown: shown(e, palette) ?? rest, offset: e.scrollOffset, scroll: scroll))
            if e.kind.isScroll { scroll = before.count - 1 }
        }
        for child in Painter.children(e) { record(child, in: scroll, pass, palette, &before) }
    }

    private func curve(_ e: Element) -> LoomCurve? {
        let own = min(e.style.animation, Self.longest)
        return own > 0 ? e.style.animationCurve ?? LoomCurve(kind: .timing("default"), duration: own, delay: 0) : shared
    }

    private func follow(_ before: [Before], to root: Element, _ palette: Palette) {
        for old in before where old.element.rendered && (old.element.parent != nil || old.element === root) {
            let e = old.element, id = ObjectIdentifier(e)
            var rest = old.rest, from = old.shown
            if e.sticksToBottom {
                let moved = Double(old.offset.y - e.scrollOffset.y), screen = Double(e.frame.height), reach = abs(moved) > screen ? screen / 2 : screen
                rest.slide += moved
                from.slide = max(-reach, min(reach, from.slide + moved))
                if let start = tracks[id]?.from.slide { tracks[id]?.from.slide = max(-reach, min(reach, start)) }
            } else if e.layoutParentKind == .list || e.layoutParentKind == .hlist, let scroll = old.scroll.map({ before[$0] }),
                      !scroll.element.sticksToBottom || curve(scroll.element) == nil {
                let x = scroll.element.scrollOffset.x - scroll.offset.x, y = scroll.element.scrollOffset.y - scroll.offset.y
                rest.center = rest.center.moved(x, y)
                from.center = from.center.moved(x, y)
                if let start = tracks[id]?.from.center { tracks[id]?.from.center = start.moved(x, y) }
            }
            let motion = curve(e), color = e.style.colorCurve ?? motion
            guard motion != nil || color != nil else { continue }
            let next = Appearance(e, palette)
            guard rest != next else { continue }
            var track = tracks[id] ?? Track(element: e, from: from)
            for (i, property) in Property.all.enumerated() where property.differs(rest, next) {
                guard let curve = property.colors ? color : motion, curve.duration > 0, (curve.delay + curve.duration).isFinite else { continue }
                property.move(&track.from, from, 0)
                track.tweens[i] = Tween(start: time, curve: curve)
            }
            if track.tweens.contains(where: { $0 != nil }) { tracks[id] = track }
        }
    }

    func shown(_ e: Element, _ palette: Palette) -> Appearance? {
        guard let track = tracks[ObjectIdentifier(e)] else { return nil }
        var look = Appearance(e, palette)
        for (property, tween) in zip(Property.all, track.tweens) {
            guard let tween else { continue }
            let k = tween.curve.progress(at: time - tween.start)
            property.move(&look, track.from, k.isFinite ? k : 1)
        }
        look.size = CGSize(width: max(0, look.size.width), height: max(0, look.size.height))
        look.opacity = max(0, min(1, look.opacity))
        look.radii = look.radii.clamped(look.size)
        look.border = max(0, look.border)
        return look
    }
}
