import Foundation
import LoomCore
@_exported import struct LoomCore.LoomColorFilter
import LoomGeometry

public enum LoomWallpaperMode: Equatable {
    case color(CGColor)
    case gradient([CGColor], rotation: CGFloat)
    case pattern(CGImage, size: CGSize, colors: [CGColor], intensity: CGFloat, rotation: CGFloat)

    public static func == (a: LoomWallpaperMode, b: LoomWallpaperMode) -> Bool {
        switch (a, b) {
        case let (.color(x), .color(y)): return x == y
        case let (.gradient(x, r1), .gradient(y, r2)): return x == y && r1 == r2
        case let (.pattern(i1, s1, c1, n1, r1), .pattern(i2, s2, c2, n2, r2)): return i1 === i2 && s1 == s2 && c1 == c2 && n1 == n2 && r1 == r2
        default: return false
        }
    }
}

public typealias FontSize = CGFloat

public extension FontSize {
    static let small: CGFloat = 11.0
    static let short: CGFloat = 12.0
    static let text: CGFloat = 13.0
    static let title: CGFloat = 14.0
    static let header: CGFloat = 15.0
    static let huge: CGFloat = 18.0
}

public extension LoomFont {
    static func themed(_ size: FontSize, weight: LoomFontWeight, italic: Bool = false) -> LoomFont { LoomFontFamily.current.font(size, weight: weight, italic: italic) }
    static func normal(_ size: FontSize) -> LoomFont { LoomFontFamily.current.normal(size) }
    static func normalMonospaced(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .regular) }
    static func light(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .light) }
    static func italic(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .regular, italic: true) }
    static func boldItalic(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .medium, italic: true) }
    static func italicMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .regular, italic: true) }
    static func semiboldItalicMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .semibold, italic: true) }
    static func semiboldMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .semibold) }
    static func avatar(_ size: FontSize) -> LoomFont {
        if #available(macOS 10.15, *) { return LoomFontFamily.rounded.font(size, weight: .bold) }
        return LoomFont.named(".SFCompactRounded-Semibold", size: size) ?? .systemFont(ofSize: size, weight: .heavy)
    }
    static func digits(_ size: FontSize, weight: LoomFontWeight = .regular) -> LoomFont { LoomFontFamily.current.digits(size, weight: weight) }
    static func serif(_ size: FontSize, weight: LoomFontWeight = .regular, italic: Bool = false) -> LoomFont {
        LoomFontFamily.serif.font(size, weight: weight, italic: italic)
    }
    static func medium(_ size: FontSize) -> LoomFont { LoomFontFamily.current.medium(size) }
    static func semibold(_ size: FontSize) -> LoomFont { LoomFontFamily.current.bold(size) }
    static func bold(_ size: FontSize) -> LoomFont { LoomFontFamily.current.bold(size) }
    static func code(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .medium) }
}

public struct LoomFontFamily: Hashable {
    public let id: String
    private let text: (CGFloat, LoomFontWeight, Bool) -> LoomFont
    private let tabular: ((CGFloat, LoomFontWeight) -> LoomFont)?

    public init(id: String, font: @escaping (_ size: CGFloat, _ weight: LoomFontWeight, _ italic: Bool) -> LoomFont,
                digits: ((_ size: CGFloat, _ weight: LoomFontWeight) -> LoomFont)? = nil) {
        self.id = id
        self.text = font
        self.tabular = digits
    }

    public static let system = LoomFontFamily(id: "system", font: { size, weight, italic in
        styled(.systemFont(ofSize: size, weight: weight), italic: italic)
    }, digits: { .monospacedDigitSystemFont(ofSize: $0, weight: $1) })

    public static let rounded = designed("rounded")
    public static let serif = designed("serif")
    public static let monospaced = designed("monospaced")

    private static func designed(_ design: String) -> Self {
        Self(id: design, font: { size, weight, italic in
            let base = LoomFont.systemFont(ofSize: size, weight: weight)
            if design == "monospaced" { return styled(.loomMonospaced(ofSize: size, weight: weight), italic: italic) }
            let face = styled(base.designed(design, size: size), italic: italic)
            return italic && !face.describesItalic ? styled(base, italic: true) : face
        })
    }

    private static func styled(_ font: LoomFont, italic: Bool) -> LoomFont {
        italic ? font.italicized() : font
    }

    public init(id: String, postScriptName: String, styles: [(LoomFontWeight, String)]) {
        self.init(id: id, font: { size, weight, italic in
            let name = LoomFontFaceName.postScript(postScriptName, styles: styles, weight: weight, italic: italic)
            return LoomFont.named(name, size: size) ?? Self.system.font(size, weight: weight, italic: italic)
        })
    }

    public func font(_ size: CGFloat, weight: LoomFontWeight, italic: Bool = false) -> LoomFont {
        text(size, weight, italic)
    }

    public func normal(_ size: CGFloat) -> LoomFont { font(size, weight: .regular) }
    public func medium(_ size: CGFloat) -> LoomFont { font(size, weight: .medium) }
    public func bold(_ size: CGFloat) -> LoomFont { font(size, weight: .semibold) }

    private static let currentLock = NSLock()
    private static var storedCurrent = LoomFontFamily.system

    public static var current: LoomFontFamily {
        get {
            currentLock.lock()
            defer { currentLock.unlock() }
            return storedCurrent
        }
        set {
            currentLock.lock()
            storedCurrent = newValue
            currentLock.unlock()
        }
    }

    public func digits(_ size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        tabular?(size, weight) ?? text(size, weight, false).featured("tnum", size: size)
    }

    public static func == (lhs: LoomFontFamily, rhs: LoomFontFamily) -> Bool { lhs.id == rhs.id }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct LoomTheme {
    public var colors: [String: CGColor] {
        didSet { refreshIdentity() }
    }
    public var fontSizes: [String: (CGFloat, String)] {
        didSet { refreshIdentity() }
    }
    public var nativeFonts: [String: LoomFont] = [:] {
        didSet { refreshIdentity() }
    }
    public var fontFamily: LoomFontFamily? {
        didSet { refreshIdentity() }
    }
    public var isDark: Bool {
        didSet { refreshIdentity() }
    }
    public var colorFilter: LoomColorFilter? {
        didSet {
            if colorFilter?.isIdentity == true { colorFilter = nil }
            refreshIdentity()
        }
    }
    public private(set) var identity: Int
    private var holdsIdentity = false
    public var symbolsOnly = false
    public var images: ((String) -> CGImage?)?
    var contextImages: [String: CGImage]?
    public var icons: LoomIconSet?
    public var imageScale: CGFloat? = nil
    public var compactSegmentStyle: LoomCompactSegmentStyle?
    public var prefetchImages: (([String]) -> Void)?
    public var wallpaper: LoomWallpaperMode?
    public var wallpaperPhase = 0
    public var wallpaperProvider: (() -> (mode: LoomWallpaperMode?, phase: Int))?
    public var hostTextContentFilter: LoomHostTextContentFilter?

    public init(colors: [String: CGColor], fontSizes: [String: (CGFloat, String)]? = nil, isDark: Bool, images: ((String) -> CGImage?)? = nil) {
        self.colors = colors
        self.fontSizes = fontSizes ?? LoomBasePalette.fontSizes
        self.isDark = isDark
        self.images = images
        self.identity = LoomTheme.identity(colors, self.fontSizes, [:], isDark, nil, nil)
    }

    private mutating func refreshIdentity() {
        guard !holdsIdentity else { return }
        identity = LoomTheme.identity(colors, fontSizes, nativeFonts, isDark, colorFilter, fontFamily)
    }

    mutating func restyle(colors: [String: CGColor], fontSizes: [String: (CGFloat, String)], nativeFonts: [String: LoomFont], identity: Int) {
        holdsIdentity = true
        self.colors = colors
        self.fontSizes = fontSizes
        self.nativeFonts = nativeFonts
        holdsIdentity = false
        self.identity = identity
    }

    static func identity(_ colors: [String: CGColor], _ fonts: [String: (CGFloat, String)], _ nativeFonts: [String: LoomFont], _ dark: Bool, _ filter: LoomColorFilter?, _ family: LoomFontFamily?) -> Int {
        LoomThemeIdentity.of(colors: colors, fontSizes: fonts, fonts: nativeFonts, isDark: dark, filter: filter, family: family) { color, hasher in
            hasher.combine(color.numberOfComponents)
            if let components = color.components { for value in components { hasher.combine(value) } }
        }
    }

    public func samePalette(_ other: LoomTheme) -> Bool {
        identity == other.identity && colorFilter == other.colorFilter && symbolsOnly == other.symbolsOnly && isDark == other.isDark && imageScale == other.imageScale && icons === other.icons
            && compactSegmentStyle == other.compactSegmentStyle && colors == other.colors && sameFonts(other)
    }

    func resolvedImageScale(fallback: CGFloat) -> CGFloat {
        max(1, imageScale ?? fallback)
    }

    public func sameFonts(_ other: LoomTheme) -> Bool {
        nativeFonts == other.nativeFonts && fontFamily == other.fontFamily && LoomThemeIdentity.sameFontSizes(fontSizes, other.fontSizes)
    }

    public static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        LoomRGBA(rgb: hex, Double(alpha)).cgColor
    }

    public static let light = base(dark: false)
    public static let dark = base(dark: true)

    private static func base(dark: Bool) -> LoomTheme {
        LoomTheme(colors: LoomBasePalette.colors(dark: dark).mapValues(\.cgColor).merging(systemColors(dark: dark)) { $1 }, isDark: dark)
    }

    public func color(_ ref: ColorRef?, default d: String) -> CGColor {
        guard let ref = ref else { return colors[d] ?? LoomTheme.rgb(0) }
        return resolve(ref) ?? colors[d] ?? LoomTheme.rgb(0)
    }

    public func colorOrNil(_ ref: ColorRef?) -> CGColor? {
        guard let ref = ref else { return nil }
        return resolve(ref)
    }

    func resolve(_ ref: ColorRef) -> CGColor? {
        NativeColorResolver(colors: colors, isDark: isDark, filter: colorFilter).resolve(ref)
    }

    static func weight(_ name: String) -> LoomFontWeight {
        switch name {
        case "ultraLight": return .ultraLight
        case "thin": return .thin
        case "light": return .light
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        case "heavy": return .heavy
        case "black": return .black
        default: return .regular
        }
    }

    public mutating func setNativeRichTruncationInk(_ ink: CGColor, for style: String) {
        colors[Self.nativeRichTruncationKey(style)] = ink
    }

    func nativeRichTruncationInk(_ style: String) -> ColorRef? {
        let key = Self.nativeRichTruncationKey(style)
        return colors[key].map { _ in .token(key) }
    }

    private static func nativeRichTruncationKey(_ style: String) -> String {
        "nativeRichTruncation." + style
    }

    func nativeFont(_ spec: FontSpec) -> LoomFont? {
        spec.hostFont(in: nativeFonts) { $0.pointSize }
    }

    public func font(_ spec: FontSpec) -> LoomFont {
        if let nativeFont = nativeFont(spec) { return nativeFont }
        let choice = LoomThemeFontChoice(spec, fontSizes: fontSizes)
        let size = choice.size
        let weight = LoomTheme.weight(choice.weight)
        let font: LoomFont
        switch choice.face {
        case .digits: font = fontFamily?.digits(size, weight: weight) ?? LoomFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        case .monospaced: font = LoomFont.monospacedSystemFont(ofSize: size, weight: weight)
        case .host: font = LoomTextMetrics.hostFont(size: size, weight: weight) ?? LoomFont.systemFont(ofSize: size, weight: weight)
        case .text: font = fontFamily?.font(size, weight: weight) ?? LoomFont.systemFont(ofSize: size, weight: weight)
        }
        let designed = choice.design.map { font.designed($0, size: size) } ?? font
        guard let features = choice.features else { return designed }
        return designed.featured(features, size: size)
    }
}

public struct LoomUIContext {
    #if DEBUG
    public struct LiveAppearance {
        let theme: (LoomTheme) -> LoomTheme
        let observe: (@escaping () -> Void) -> LoomLiveRevisions.Subscription

        public init(theme: @escaping (LoomTheme) -> LoomTheme,
                    observe: @escaping (@escaping () -> Void) -> LoomLiveRevisions.Subscription) {
            self.theme = theme
            self.observe = observe
        }
    }

    public var liveAppearance: LiveAppearance?
    #endif
    public var theme: LoomTheme
    public var localize: (String) -> String
    public var locale: Locale?
    public var timeZone: TimeZone?
    public var nativeControls: Set<NodeKind>
    public var makeNativeControl: LoomNativeControlFactory?
    public var measureNativeControl: LoomNativeControlMeasure?
    public var previewNativeControl: LoomNativeControlPreview?
    public var makeGlass: LoomGlassFactory?
    public var makeGlassGroup: LoomGlassGroupFactory?
    public var usesFrameTimers = false
    public var maximumElements = LoomRuntimeLimits.elements
    public var virtualizesLists = true
    public var libraries: LoomLibraries = .standard
    public var format: ((String, [Value]) -> String?)?
    public var textMenu: LoomTextMenuPresenter?
    public var profiler: LoomProfiler?
    public var copyText: LoomTextCopier?
    public var copyAttributedText: LoomAttributedTextCopier?

    public func makeEnvironment() -> LoomEnvironment {
        ContextEnvironment(self)
    }

    public init(theme: LoomTheme, localize: @escaping (String) -> String, nativeControls: Set<NodeKind> = [], makeNativeControl: LoomNativeControlFactory? = nil, measureNativeControl: LoomNativeControlMeasure? = nil) {
        self.theme = theme
        self.localize = localize
        self.nativeControls = nativeControls
        self.makeNativeControl = makeNativeControl
        self.measureNativeControl = measureNativeControl
    }
}

final class ContextEnvironment: LoomEnvironment, LoomTextFontProvider, LoomSpanTextLayout, LoomSeedObserver {
    var onSeed: ((Int) -> Void)?
    func seed(_ value: Int) { onSeed?(value) }
    var theme: LoomTheme {
        didSet { detachedTextSystem?.theme = theme }
    }
    weak var textSystem: TextSystem?
    private var detachedTextSystem: TextSystem?
    let localize: (String) -> String
    let locale: Locale?
    let timeZone: TimeZone?
    var loomLocale: Locale { locale ?? LoomEnvironmentDefaults.locale }
    var loomTimeZone: TimeZone { timeZone ?? LoomEnvironmentDefaults.timeZone }
    let format: ((String, [Value]) -> String?)?
    init(_ context: LoomUIContext) {
        self.theme = context.theme
        self.localize = context.localize
        self.locale = context.locale
        self.timeZone = context.timeZone
        self.format = context.format
    }
    func localized(_ key: String) -> String { localize(key) }
    func formatted(_ key: String, _ args: [Value]) -> String? { format?(key, args) }
    func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont? {
        theme.font(FontSpec(style: style, size: size, weight: weight))
    }
    func loomSpanTextSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
        if let textSystem {
            detachedTextSystem = nil
            return textSystem.spanSize(spans, style: style, maxWidth: maxWidth, lineLimit: lineLimit)
        }
        let detached = detachedTextSystem ?? TextSystem(theme: theme, hostTextRegistry: nil)
        detachedTextSystem = detached
        return detached.spanSize(spans, style: style, maxWidth: maxWidth, lineLimit: lineLimit)
    }
}

public final class LoomThemeStyle {
    private struct Applied {
        let baseIdentity: Int
        let baseColors: [String: CGColor]
        let baseFontSizes: [String: (CGFloat, String)]
        let baseNativeFonts: [String: LoomFont]
        let isDark: Bool
        let colorFilter: LoomColorFilter?
        let fontFamily: LoomFontFamily?
        let colors: [String: CGColor]
        let fontSizes: [String: (CGFloat, String)]
        let nativeFonts: [String: LoomFont]
        let identity: Int

        func matches(_ theme: LoomTheme) -> Bool {
            baseIdentity == theme.identity && isDark == theme.isDark && colorFilter == theme.colorFilter && fontFamily == theme.fontFamily && baseColors == theme.colors &&
                baseNativeFonts == theme.nativeFonts && LoomThemeIdentity.sameFontSizes(baseFontSizes, theme.fontSizes)
        }
    }

    public let colors: [String: CGColor]
    public let fontSizes: [String: CGFloat]
    private let lock = NSLock()
    private var applied: Applied?
    private var computeCount = 0

    public init(colors: [String: CGColor] = [:], fontSizes: [String: CGFloat] = [:]) {
        self.colors = colors
        self.fontSizes = fontSizes
    }

    public var isEmpty: Bool { colors.isEmpty && fontSizes.isEmpty }

    var computations: Int {
        lock.lock()
        defer { lock.unlock() }
        return computeCount
    }

    public func apply(to theme: inout LoomTheme) {
        guard !isEmpty else { return }
        lock.lock()
        let known = applied
        lock.unlock()
        if let known, known.matches(theme) {
            theme.restyle(colors: known.colors, fontSizes: known.fontSizes, nativeFonts: known.nativeFonts, identity: known.identity)
            return
        }
        var colors = theme.colors
        for (key, color) in self.colors { colors[key] = color }
        var fonts = theme.fontSizes
        var native = theme.nativeFonts
        for (key, size) in fontSizes {
            fonts[key] = (size, theme.fontSizes[key]?.1 ?? "regular")
            native[key] = nil
        }
        let identity = LoomTheme.identity(colors, fonts, native, theme.isDark, theme.colorFilter, theme.fontFamily)
        let made = Applied(baseIdentity: theme.identity, baseColors: theme.colors, baseFontSizes: theme.fontSizes, baseNativeFonts: theme.nativeFonts,
                           isDark: theme.isDark, colorFilter: theme.colorFilter, fontFamily: theme.fontFamily, colors: colors, fontSizes: fonts, nativeFonts: native, identity: identity)
        lock.lock()
        applied = made
        computeCount += 1
        lock.unlock()
        theme.restyle(colors: colors, fontSizes: fonts, nativeFonts: native, identity: identity)
    }
}

extension LoomTheme {
    public static func usesDocumentTokens(_ meta: LoomRecord) -> Bool {
        meta["tokens"] != nil || meta["tokensState"]?.asString != nil
    }

    public func applyingDocumentTokens(_ meta: LoomRecord, state: Value? = nil) -> LoomTheme {
        var overrides: [(String, Value)] = []
        if case let .record(tokens)? = meta["tokens"] { overrides += tokens.dictionary.map { ($0.key, $0.value) } }
        if case let .record(tokens)? = state { overrides += tokens.dictionary.map { ($0.key, $0.value) } }
        guard !overrides.isEmpty else { return self }
        var colors = self.colors
        for (name, value) in overrides {
            guard let text = value.asString, let ref = ColorRef(string: text), let color = colorOrNil(ref) else { continue }
            colors[name] = color
        }
        guard colors != self.colors else { return self }
        var theme = self
        theme.colors = colors
        return theme
    }
}
