import CLoomHost
import Foundation
import LoomCore

final class VoiceBlob {
    struct Reach: Equatable {
        static let usual = [Reach(least: 0, most: 0), Reach(least: 0.7, most: 0.8), Reach(least: 0.8, most: 0.9)]
        private static let limit = 10.0
        var least: Double
        var most: Double

        var isVisible: Bool { least > 0 || most > 0 }

        func scale(_ level: Double) -> Double { least + (most - least) * level }

        static func read(_ value: Value) -> [Reach] {
            guard let list = value.asList, list.count == 3 else { return usual }
            return zip(list, usual).map { item, usual in
                let pair = (item.asList ?? []).prefix(2).map { $0.asFiniteDouble.map { max(0, min(limit, $0)) } }
                let least = pair.first ?? nil, most = pair.last ?? nil
                return Reach(least: least ?? usual.least, most: most ?? least ?? usual.most)
            }
        }
    }

    struct Ring {
        private static let corners = 8
        private static let handle = 4 / 3 * tan(.pi / 2 / Double(corners)) / sin(.pi / Double(corners)) / 2
        private static let shortest = 1.0 / 7
        private var from: [CGPoint]
        private var to: [CGPoint]
        private var began = 0.0
        private(set) var duration = 1.0
        private var loudest = 0.0

        init(_ random: inout LoomGlassWaveRandom) {
            to = Self.shape(&random)
            from = to
        }

        private static func shape(_ random: inout LoomGlassWaveRandom) -> [CGPoint] {
            let step = 2 * .pi / Double(corners), start = step * random.next(), least = 1 / 1.1
            return (0..<corners).map { i in
                let radius = (least + random.next() * (1 - least)) / 2
                let angle = start + Double(i) * step * (1 + step * 0.1 * (random.next() - 0.5))
                return CGPoint(x: sin(angle) * radius, y: cos(angle) * radius)
            }
        }

        mutating func hear(_ level: Double) { loudest = max(loudest, level) }

        mutating func turn(at time: Double, _ random: inout LoomGlassWaveRandom) {
            from = to
            to = Self.shape(&random)
            began = time
            duration = 1 / (1.5 + 5.5 * loudest)
            loudest = 0
        }

        mutating func advance(to time: Double, _ random: inout LoomGlassWaveRandom) {
            let end = began + duration
            guard time >= end else { return }
            turn(at: time - end < Self.shortest ? end : time, &random)
        }

        mutating func freeze(at time: Double) {
            to = outline(at: time)
            from = to
        }

        func outline(at time: Double) -> [CGPoint] {
            let t = CGFloat(LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0).progress(at: time - began))
            return zip(from, to).map { CGPoint(x: $0.x + ($1.x - $0.x) * t, y: $0.y + ($1.y - $0.y) * t) }
        }

        func trace(on c: Canvas, _ size: CGSize, at time: Double) {
            let points = outline(at: time).map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }, count = points.count
            let tangents = points.indices.map { i in
                let a = points[(i + count - 1) % count], b = points[(i + 1) % count]
                let length = max(hypot(b.x - a.x, b.y - a.y), .leastNonzeroMagnitude)
                return CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
            }
            loom_path_begin()
            c.move(Double(points[0].x), Double(points[0].y))
            for i in points.indices {
                let j = (i + 1) % count, a = points[i], b = points[j]
                let reach = CGFloat(Self.handle) * hypot(b.x - a.x, b.y - a.y)
                c.cubic(Double(a.x + tangents[i].x * reach), Double(a.y + tangents[i].y * reach),
                        Double(b.x - tangents[j].x * reach), Double(b.y - tangents[j].y * reach), Double(b.x), Double(b.y))
            }
            loom_path_close()
        }
    }

    private static let arrival = LoomCurve(kind: .spring(mass: 5, stiffness: 900, damping: 88, springDuration: 0.856), duration: 0.6, delay: 0)
    private static let retreat = LoomCurve(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.6, delay: 0)
    private static let folded = 0.1

    let reaches: [Reach]
    private var random: LoomGlassWaveRandom
    private(set) var rings: [Ring]
    private var isActive = false
    private var heard: Double?
    private var loudness = 0.0
    private var level = (from: 0.0, to: 0.0, since: 0.0)
    private var spread = (from: 0.0, to: 0.0, since: -Double.infinity)

    init(_ reaches: [Reach] = Reach.usual, seed: Int? = nil) {
        self.reaches = reaches
        var random = LoomGlassWaveRandom(seed: seed)
        rings = [Ring(&random), Ring(&random)]
        self.random = random
    }

    static func of(_ e: Element) -> VoiceBlob {
        let reaches = Reach.read(e.style.blobs)
        if let known = e.renderObject as? VoiceBlob, known.reaches == reaches { return known }
        let made = VoiceBlob(reaches)
        e.renderObject = made
        return made
    }

    private var hasRings: Bool { reaches[1].isVisible || reaches[2].isVisible }

    func level(at time: Double) -> Double {
        let left = (level.from - level.to) * pow(0.9, max(0, time - level.since) * 60)
        return abs(left) < 0.001 ? level.to : level.to + left
    }

    func spread(at time: Double) -> Double {
        spread.from + (spread.to - spread.from) * (isActive ? Self.arrival : Self.retreat).progress(at: time - spread.since)
    }

    func isMoving(at time: Double) -> Bool {
        guard isActive else { return hasRings && Self.retreat.progress(at: time - spread.since) < 1 }
        return hasRings || level(at: time) != level.to
    }

    func update(_ value: Double, max limit: Double, animated: Bool, at time: Double) {
        if value != heard {
            heard = value
            let share = value / (limit > 0 ? limit : 1)
            loudness = share > 0 ? min(1, share) : 0
            for i in rings.indices { rings[i].hear(loudness) }
            if isActive { level = (level(at: time), loudness, time) }
        }
        if animated != isActive {
            let reached = level(at: time)
            level = (reached, animated ? loudness : reached, time)
            spread = (max(Self.folded, spread(at: time)), animated ? 1 : Self.folded, time)
            for i in rings.indices { if animated { rings[i].turn(at: time, &random) } else { rings[i].freeze(at: time) } }
            isActive = animated
        } else if isActive {
            for i in rings.indices { rings[i].advance(to: time, &random) }
        }
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ ink: Ink, at time: Double) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let level = level(at: time), spread = spread(at: time)
        var c = c
        c.t = Affine.translation(Double(bounds.midX), Double(bounds.midY)).then(c.t)
        for (ring, layer) in zip(rings, [(reach: reaches[2], alpha: 0.15), (reach: reaches[1], alpha: 0.3)]) {
            let scale = CGFloat(layer.reach.scale(level) * spread)
            guard scale > 0 else { continue }
            ring.trace(on: c, CGSize(width: bounds.width * scale, height: bounds.height * scale), at: time)
            loom_path_fill(ink.faded(layer.alpha * c.alpha).packed, false)
        }
        let side = min(bounds.width, bounds.height) * CGFloat(reaches[0].scale(level))
        c.fill(CGRect(x: -side / 2, y: -side / 2, width: side, height: side), Radii(Double(side) / 2), ink)
    }
}

extension Painter {
    func voiceBlob(_ e: Element, _ c: Canvas, _ bounds: CGRect) -> Bool {
        let s = e.style, blob = VoiceBlob.of(e)
        blob.update(s.value, max: s.maxValue, animated: s.animated, at: time)
        blob.paint(c, bounds, palette.ink(s.foreground ?? s.tint, "accent"), at: time)
        return blob.isMoving(at: time)
    }
}
