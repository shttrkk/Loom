import Foundation

public struct LoomRGBA: Hashable {
    public var r, g, b, a: Double

    @inlinable public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    @inlinable public init(rgb: UInt32, _ alpha: Double = 1) {
        self.init(Double(rgb >> 16 & 0xff) / 255, Double(rgb >> 8 & 0xff) / 255, Double(rgb & 0xff) / 255, alpha)
    }

    @inlinable public init(rgba: UInt32) { self.init(rgb: rgba >> 8, Double(rgba & 0xff) / 255) }

    init(components: [Double]) { self.init(components[0], components[1], components[2], components[3]) }

    public static let clear = LoomRGBA(0, 0, 0, 0)

    var components: [Double] { [r, g, b, a] }

    @inlinable public var packed: UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32((max(0, min(1, v)) * 255).rounded()) }
        return byte(r) << 24 | byte(g) << 16 | byte(b) << 8 | byte(a)
    }

    @inlinable public func faded(_ k: Double) -> LoomRGBA { LoomRGBA(r, g, b, a * k) }
    @inlinable public func opaque(_ alpha: Double) -> LoomRGBA { LoomRGBA(r, g, b, alpha) }

    @inlinable public func mixed(_ o: LoomRGBA, _ t: Double) -> LoomRGBA {
        LoomRGBA(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t, a + (o.a - a) * t)
    }

    public func mixedPremultiplied(_ o: LoomRGBA, _ t: Double) -> LoomRGBA {
        LoomRGBA(components: ColorRef.mixedComponents(components, o.components, t))
    }

    public func shaded(_ k: Double) -> LoomRGBA {
        LoomRGBA(components: ColorRef.scaledBrightness(components, k))
    }

    public var hsb: (h: Double, s: Double, b: Double) {
        let high = max(r, g, b), low = min(r, g, b), delta = high - low
        guard delta > 0 else { return (0, 0, high) }
        var hue: Double
        if high == r {
            hue = (g - b) / delta
        } else if high == g {
            hue = (b - r) / delta + 2
        } else {
            hue = (r - g) / delta + 4
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, delta / high, high)
    }

    public init(h: Double, s: Double, v: Double, a: Double) {
        let turn = h.isFinite ? (h - h.rounded(.down)) * 6 : 0
        let f = turn - turn.rounded(.down)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch Int(turn) % 6 {
        case 0: self.init(v, t, p, a)
        case 1: self.init(q, v, p, a)
        case 2: self.init(p, v, t, a)
        case 3: self.init(p, q, v, a)
        case 4: self.init(t, p, v, a)
        default: self.init(v, p, q, a)
        }
    }

    public func mixedHSB(_ o: LoomRGBA, _ t: Double) -> LoomRGBA {
        let from = hsb, to = o.hsb
        var arc = to.h - from.h
        if arc > 0.5 { arc -= 1 }
        if arc < -0.5 { arc += 1 }
        let hue = (from.h + arc * t + 1).truncatingRemainder(dividingBy: 1)
        return LoomRGBA(h: hue, s: from.s + (to.s - from.s) * t, v: from.b + (to.b - from.b) * t, a: a + (o.a - a) * t)
    }
}

public struct LoomColorFilter: Hashable {
    public let saturation: Double
    public let tint: UInt32?

    public init(saturation: Double = 1, tint: UInt32? = nil) {
        self.saturation = saturation.isFinite ? max(0, min(1, saturation)) : 1
        self.tint = tint.map { $0 & 0xffffff }
    }

    public var isIdentity: Bool { saturation >= 1 && tint == nil }

    public var matrix: [[Double]] {
        let luma: [Double] = [0.299, 0.587, 0.114]
        var scale: [Double] = [1, 1, 1]
        if let tint {
            scale = [Double((tint >> 16) & 0xff) / 255, Double((tint >> 8) & 0xff) / 255, Double(tint & 0xff) / 255]
        }
        var rows: [[Double]] = []
        for output in 0..<3 {
            var row: [Double] = []
            for input in 0..<3 {
                let own: Double = output == input ? saturation : 0
                row.append((own + (1 - saturation) * luma[input]) * scale[output])
            }
            rows.append(row)
        }
        return rows
    }

    public func apply(_ color: LoomRGBA) -> LoomRGBA {
        guard !isIdentity else { return color }
        let rgb = matrix.map { row in min(1, max(0, row[0] * color.r + row[1] * color.g + row[2] * color.b)) }
        return LoomRGBA(rgb[0], rgb[1], rgb[2], color.a)
    }
}

public protocol LoomColorResolver {
    associatedtype Color
    var isDark: Bool { get }
    func named(_ token: String) -> Color?
    func literal(_ rgba: UInt32) -> Color
    func faded(_ color: Color, _ opacity: Double) -> Color
    func opaque(_ color: Color, _ alpha: Double) -> Color
    func shaded(_ color: Color, _ factor: Double) -> Color?
    func mixed(_ from: Color, _ to: Color, _ fraction: Double) -> Color?
    func mixedPremultiplied(_ from: Color, _ to: Color, _ fraction: Double) -> Color?
    func mixedHSB(_ from: Color, _ to: Color, _ fraction: Double) -> Color?
}

public extension LoomColorResolver {
    @inlinable func resolve(_ ref: ColorRef) -> Color? {
        switch ref {
        case let .token(name): return named(name) ?? derived(name)
        case let .rgba(value): return literal(value)
        case let .themed(light, dark): return resolve(isDark ? dark : light)
        case let .alpha(base, opacity): return resolve(base).map { faded($0, opacity) }
        case let .fixed(base, alpha): return resolve(base).map { opaque($0, alpha) }
        case let .shade(base, factor): return resolve(base).flatMap { shaded($0, factor) }
        case let .mix(from, to, fraction):
            guard let a = resolve(from), let b = resolve(to) else { return nil }
            return mixedPremultiplied(a, b, fraction)
        case let .mixColors(from, to, fraction):
            guard let a = resolve(from), let b = resolve(to) else { return nil }
            return mixed(a, b, fraction)
        case let .mixHSB(from, to, fraction):
            guard let a = resolve(from), let b = resolve(to) else { return nil }
            return mixedHSB(a, b, fraction)
        }
    }

    @inlinable func derived(_ token: String) -> Color? {
        guard let shade = ColorRef.derivedShade(token), let base = named(shade.base) else { return nil }
        return shaded(base, shade.factor)
    }
}

public extension ColorRef {
    static func derivedShade(_ token: String) -> (base: String, factor: Double)? {
        if token.hasSuffix(".darker") { return (String(token.dropLast(7)), 0.85) }
        if token.hasSuffix(".lighter") { return (String(token.dropLast(8)), 1.15) }
        return nil
    }
}

public enum LoomBasePalette {
    private static let pairs: [String: (light: UInt32, dark: UInt32)] = [
        "text": (0x000000, 0xffffff), "secondary": (0x8e8e93, 0x8e8e93), "muted": (0x6e6e73, 0x98989d), "accent": (0x2481cc, 0x3e88f7), "accentText": (0xffffff, 0xffffff),
        "background": (0xffffff, 0x1c1c1e), "groupedBackground": (0xf4f4f5, 0x1c1c1e), "surface": (0xf4f4f5, 0x2c2c2e), "card": (0xffffff, 0x242426), "separator": (0xe3e3e8, 0x3a3a3c),
        "red": (0xff3b30, 0xff453a), "green": (0x34c759, 0x30d158), "orange": (0xff9500, 0xff9f0a), "blue": (0x007aff, 0x0a84ff), "yellow": (0xffcc00, 0xffd60a),
        "purple": (0xaf52de, 0xbf5af2), "pink": (0xff2d55, 0xff375f), "gray": (0x8e8e93, 0x8e8e93), "teal": (0x30b0c7, 0x40c8e0), "indigo": (0x5856d6, 0x5e5ce6),
        "white": (0xffffff, 0xffffff), "black": (0x000000, 0x000000), "track": (0xe5e5ea, 0x3a3a3c),
    ]

    public static func colors(dark: Bool) -> [String: LoomRGBA] {
        var colors = pairs.mapValues { LoomRGBA(rgb: dark ? $0.dark : $0.light) }
        colors["clear"] = .clear
        colors["overlay"] = LoomRGBA(0, 0, 0, dark ? 0.6 : 0.4)
        return colors
    }

    public static let fontSizes: [String: (CGFloat, String)] = [
        "largeTitle": (26, "bold"), "title": (20, "semibold"), "title2": (17, "semibold"), "headline": (15, "semibold"),
        "body": (13, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"), "caption": (11, "regular"), "footnote": (10, "regular"),
    ]
}
