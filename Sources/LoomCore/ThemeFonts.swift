import Foundation

public struct LoomThemeFontChoice: Equatable {
    public enum Face {
        case text, digits, monospaced, host
    }

    public let size: CGFloat
    public let weight: String
    public let face: Face
    public let design: String?
    public let features: String?

    public init(_ spec: FontSpec, fontSizes: [String: (CGFloat, String)]) {
        let base = fontSizes[spec.style ?? "body"] ?? fontSizes["body"] ?? (13, "regular")
        let designName = spec.designName
        size = max(1, min(200, spec.size ?? base.0))
        weight = spec.weight ?? base.1
        if spec.digits == true {
            face = .digits
        } else if spec.monospaced == true {
            face = .monospaced
        } else {
            face = designName == "app" ? .host : .text
        }
        design = designName == "app" ? nil : designName
        features = spec.features
    }
}

public extension FontSpec {
    @inlinable func hostFont<Font>(in fonts: [String: Font], pointSize: (Font) -> CGFloat) -> Font? {
        guard let style, digits != true, monospaced != true, designName == nil, featureSet == 0 else { return nil }
        func fits(_ font: Font) -> Bool { size.map { $0 == pointSize(font) } ?? true }
        if let weight, let variant = fonts["\(style).\(weight)"], fits(variant) { return variant }
        guard let font = fonts[style], fits(font) else { return nil }
        return font
    }
}

public enum LoomFontFaceName {
    public static func postScript<Weight: Comparable>(_ family: String, styles: [(Weight, String)], weight: Weight, italic: Bool) -> String {
        let face = styles.last(where: { $0.0 <= weight })?.1 ?? "Regular"
        let suffix = italic ? (face == "Regular" ? "" : face) + "Italic" : face
        return suffix.isEmpty ? family : family + "-" + suffix
    }
}

public enum LoomThemeIdentity {
    @inlinable public static func of<Color>(colors: [String: Color], fontSizes: [String: (CGFloat, String)], fonts: some Hashable, isDark: Bool,
                                            filter: LoomColorFilter?, family: some Hashable, hashColor: (Color, inout Hasher) -> Void) -> Int {
        var colorHash = 0
        for (name, color) in colors {
            var hasher = Hasher()
            hasher.combine(name)
            hashColor(color, &hasher)
            colorHash = colorHash &+ hasher.finalize()
        }
        var fontHash = 0
        for (style, font) in fontSizes {
            var hasher = Hasher()
            hasher.combine(style)
            hasher.combine(font.0)
            hasher.combine(font.1)
            fontHash = fontHash &+ hasher.finalize()
        }
        var hasher = Hasher()
        hasher.combine(colorHash)
        hasher.combine(fontHash)
        hasher.combine(fonts)
        hasher.combine(isDark)
        hasher.combine(filter)
        hasher.combine(family)
        return hasher.finalize()
    }

    public static func sameFontSizes(_ a: [String: (CGFloat, String)], _ b: [String: (CGFloat, String)]) -> Bool {
        a.count == b.count && a.allSatisfy { style, font in b[style].map { $0 == font } ?? false }
    }
}
