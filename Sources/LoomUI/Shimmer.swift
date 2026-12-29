import LoomCore

final class LoomShimmerLayer: LoomActionlessCALayer {
    let band = LoomShimmerBandLayer()

    override init() {
        super.init()
        masksToBounds = true
        addSublayer(band)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }
}

final class LoomShimmerBandLayer: LoomActionlessCALayer {
    var sweep: LoomShimmerSweep?
    var image: LoomShimmerImageKey?
    var outside: LoomShimmerOutsideLayer?
}

struct LoomShimmerImageKey: Hashable {
    var fill: CGColor
    var shine: CGColor
    var band: CGFloat
    var vertical: Bool
    var space: CGColorSpace
}

enum LoomShimmer {
    static let animationKey = "shimmer"
    private static let lock = NSLock()
    private static var bands: [LoomShimmerImageKey: CGImage] = [:]
    private static var order: [LoomShimmerImageKey] = []
    private static var motions: [LoomShimmerMotion: CAAnimation] = [:]
    private static let limit = LoomShimmerLayout.cacheLimit

    static func image(_ key: LoomShimmerImageKey) -> CGImage? {
        lock.lock()
        if let hit = bands[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        guard let made = draw(key) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        LoomShimmerLayout.evictFIFO(cache: &bands, order: &order, inserting: key, value: made, limit: limit)
        return made
    }

    private static func draw(_ key: LoomShimmerImageKey) -> CGImage? {
        guard let bitmap = LoomShimmerLayout.bandBitmap(band: key.band, vertical: key.vertical),
              let ctx = LoomRasterSpace.context(width: bitmap.width, height: bitmap.height, space: key.space) else { return nil }
        let rect = CGRect(origin: .zero, size: bitmap.size)
        ctx.translateBy(x: 0, y: bitmap.size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.clear(rect)
        ctx.setFillColor(key.fill)
        ctx.fill(rect)
        ctx.clip(to: rect)
        let clear = key.shine.copy(alpha: 0) ?? key.shine
        var locations = LoomShimmerLayout.gradientLocations
        guard let gradient = CGGradient(colorsSpace: key.space, colors: [clear, key.shine, clear] as CFArray, locations: &locations) else { return nil }
        ctx.drawLinearGradient(gradient, start: .zero, end: bitmap.end, options: [])
        return ctx.makeImage()
    }

    static func layout(_ band: LoomShimmerBandLayer, _ sweep: LoomShimmerSweep) {
        guard band.contents != nil else {
            band.sweep = nil
            band.removeAnimation(forKey: animationKey)
            return
        }
        let frame = sweep.frame
        if band.frame != frame { band.frame = frame }
        guard band.sweep != sweep || band.animation(forKey: animationKey) == nil else { return }
        band.sweep = sweep
        band.removeAnimation(forKey: animationKey)
        band.add(animation(sweep.motion), forKey: animationKey)
    }

    static func animation(_ m: LoomShimmerMotion) -> CAAnimation {
        if let hit = motions[m] { return hit }
        let made = LoomShimmerAnimations.make(
            vertical: m.vertical,
            travel: m.travel,
            duration: m.duration,
            isStatic: m.isStatic,
            groupDuration: LoomShimmerLayout.staticGroupDuration(m.duration)
        )
        if motions.count >= 64 { motions.removeAll() }
        motions[m] = made
        return made
    }

    static func remove(_ band: LoomShimmerBandLayer, from host: CALayer) {
        band.outside?.removeFromSuperlayer()
        band.outside = nil
        band.removeFromSuperlayer()
        if host.mask is LoomShimmerCornerMask { host.mask = nil }
    }
}
