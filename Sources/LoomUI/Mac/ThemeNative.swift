import AppKit
import LoomCore

extension LoomRGBA {
    init?(_ color: CGColor, in space: CGColorSpace = LoomRasterSpace.sRGB) {
        guard let converted = color.converted(to: space, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count == 4 else { return nil }
        self.init(Double(parts[0]), Double(parts[1]), Double(parts[2]), Double(parts[3]))
    }

    var cgColor: CGColor { CGColor.loomSRGB(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }

    func cgColor(in space: CGColorSpace) -> CGColor? {
        CGColor(colorSpace: space, components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)])
    }
}

public extension LoomColorFilter {
    func apply(_ color: CGColor) -> CGColor {
        guard !isIdentity, let source = LoomRGBA(color) else { return color }
        return apply(source).cgColor
    }
}

extension LoomFont {
    var describesItalic: Bool { native.fontDescriptor.symbolicTraits.contains(.italic) }
}

struct NativeColorResolver: LoomColorResolver {
    let colors: [String: CGColor]
    let isDark: Bool
    let filter: LoomColorFilter?

    func named(_ token: String) -> CGColor? { colors[token] }

    func literal(_ rgba: UInt32) -> CGColor {
        let color = LoomRGBA(rgba: rgba).cgColor
        return filter?.apply(color) ?? color
    }

    func faded(_ color: CGColor, _ opacity: Double) -> CGColor { color.copy(alpha: color.alpha * CGFloat(opacity)) ?? color }
    func opaque(_ color: CGColor, _ alpha: Double) -> CGColor { color.copy(alpha: CGFloat(alpha)) ?? color }
    func shaded(_ color: CGColor, _ factor: Double) -> CGColor? { LoomTheme.shaded(color, CGFloat(factor)) }
    func mixed(_ from: CGColor, _ to: CGColor, _ fraction: Double) -> CGColor? { LoomTheme.mixed(from, to, CGFloat(fraction)) }

    func mixedPremultiplied(_ from: CGColor, _ to: CGColor, _ fraction: Double) -> CGColor? {
        guard let a = LoomRGBA(from), let b = LoomRGBA(to) else { return nil }
        return a.mixedPremultiplied(b, fraction).cgColor
    }

    func mixedHSB(_ from: CGColor, _ to: CGColor, _ fraction: Double) -> CGColor? {
        guard let a = LoomRGBA(from), let b = LoomRGBA(to), let space = NSColorSpace.genericRGB.cgColorSpace else { return nil }
        return a.mixedHSB(b, fraction).cgColor(in: space)
    }
}

extension LoomTheme {
    public static func systemColors(dark: Bool) -> [String: CGColor] {
        let named: [String: NSColor] = ["systemBlue": .systemBlue, "systemTeal": .systemTeal, "systemOrange": .systemOrange, "systemYellow": .systemYellow]
        var resolved: [String: CGColor] = [:]
        func resolve() {
            for (name, color) in named { resolved[name] = (color.usingColorSpace(.sRGB) ?? color).cgColor }
        }
        guard #available(macOS 10.14, *), let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) else {
            resolve()
            return resolved
        }
        if #available(macOS 11.0, *) {
            appearance.performAsCurrentDrawingAppearance(resolve)
        } else {
            let saved = NSAppearance.current
            NSAppearance.current = appearance
            resolve()
            NSAppearance.current = saved
        }
        return resolved
    }

    static func shaded(_ c: CGColor, _ amount: CGFloat) -> CGColor? {
        let key = LoomTheme.ShadeKey(color: c, amount: amount)
        if let cached = LoomTheme.shades[key] { return cached }
        let made = LoomTheme.brightness(c, amount)
        if LoomTheme.shades.count > 64 { LoomTheme.shades.removeAll() }
        LoomTheme.shades[key] = made
        return made
    }

    struct MixKey: Hashable {
        let from: CGColor
        let to: CGColor
        let fraction: CGFloat
    }

    static var mixes: [MixKey: CGColor] = [:]

    static func mixed(_ from: CGColor, _ to: CGColor, _ fraction: CGFloat) -> CGColor? {
        let key = MixKey(from: from, to: to, fraction: fraction)
        if let known = mixes[key] { return known }
        guard let blendSpace = NSColorSpace.genericRGB.cgColorSpace, let outputSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let a = LoomRGBA(from, in: blendSpace), let b = LoomRGBA(to, in: blendSpace),
              let made = a.mixed(b, Double(fraction)).cgColor(in: blendSpace)?.converted(to: outputSpace, intent: .defaultIntent, options: nil) else { return nil }
        if mixes.count > 64 { mixes.removeAll() }
        mixes[key] = made
        return made
    }

    struct ShadeKey: Hashable {
        let color: CGColor
        let amount: CGFloat
    }

    static var shades: [ShadeKey: CGColor] = [:]

    static func brightness(_ c: CGColor, _ amount: CGFloat) -> CGColor? {
        guard let color = NSColor(cgColor: c)?.usingColorSpace(.deviceRGB) else { return nil }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(hue: hue, saturation: saturation, brightness: brightness * amount, alpha: alpha).cgColor
    }
}
