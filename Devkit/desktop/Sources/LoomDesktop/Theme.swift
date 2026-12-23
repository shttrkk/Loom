import Foundation
import LoomCore
#if os(Windows)
import WinSDK
#endif

typealias Ink = LoomRGBA

struct Face: Hashable {
    var family: String
    var size: Double
    var weight: Double
    var tabular = false
}

struct Palette: LoomColorResolver {
    private struct Entry: Decodable {
        struct Font: Decodable {
            let size: Double
            let weight: String

            init(from decoder: Decoder) throws {
                var values = try decoder.unkeyedContainer()
                size = try values.decode(Double.self)
                weight = try values.decode(String.self)
            }
        }

        let colors: [String: String]
        let fonts: [String: Font]
        let isDark: Bool
    }

    private struct Slot: Decodable {
        let entry: Entry?

        init(from decoder: Decoder) throws {
            entry = try? decoder.container(keyedBy: Key.self).contains(Key(stringValue: "colors")) == true ? Entry(from: decoder) : nil
        }

        struct Key: CodingKey {
            let stringValue: String
            let intValue: Int? = nil

            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue _: Int) { nil }
        }
    }

    private(set) var colors: [String: Ink]
    private(set) var fonts: [String: (CGFloat, String)]
    let isDark: Bool

    private static let desktop: [String: (UInt32, UInt32)] = [
        "background": (0xefeff3, 0x1c1c1e), "groupedBackground": (0xefeff3, 0x1c1c1e), "highlight": (0xf0f0f3, 0x323236), "grayIcon": (0x9e9ea3, 0x7d7d82),
        "systemBlue": (0x007aff, 0x0a84ff), "systemTeal": (0x30b0c7, 0x40c8e0), "systemOrange": (0xff9500, 0xff9f0a), "systemYellow": (0xffcc00, 0xffd60a),
        "storyUnreadStart": (0x34c76f, 0x34c76f), "storyUnreadEnd": (0x3da1fd, 0x3da1fd), "storyRead": (0xd8d8e1, 0x55555a),
    ]

    private static let derived: [(String, String)] = [
        ("chatName", "text"), ("chatListHover", "highlight"), ("sidebar", "background"), ("sidebarSelected", "clear"), ("sidebarIcon", "text"), ("sidebarText", "text"),
        ("sidebarIconSelected", "accent"), ("sidebarTextSelected", "accent"), ("sidebarBadge", "accent"), ("sidebarBadgeMuted", "grayIcon"),
        ("searchField", "surface"), ("searchFieldFocused", "surface"), ("searchFieldBorder", "separator"), ("onlineDot", "accent"), ("accentIcon", "accent"), ("delivery", "accentIcon"), ("draftLabel", "red"),
        ("chatListService", "secondary"), ("chatListPreview", "secondary"), ("chatListDate", "secondary"), ("chatListArchiveName", "text"), ("sectionBar", "surface"), ("sectionBarText", "secondary"),
        ("accentFill", "accent"), ("panelBackground", "card"), ("boxTitle", "text"), ("rowText", "text"), ("controlOff", "grayIcon"), ("toggleOff", "track"), ("disabledTrack", "track"),
        ("buttonHover", "highlight"), ("buttonRipple", "highlight"), ("dangerHover", "highlight"), ("divider", "background"), ("shadowLine", "separator"),
        ("tooltip", "background"), ("tooltipText", "text"), ("tooltipBorder", "separator"), ("toast", "background"), ("toastText", "text"),
        ("filledButton", "accent"), ("accentHighlight", "accent"), ("filledButtonHover", "accentHighlight"), ("filledButtonText", "accentText"),
    ]

    init(file: URL?, name: String) throws {
        let entries = try file.map { try JSONDecoder().decode([String: Slot].self, from: Data(contentsOf: $0)).compactMapValues(\.entry) } ?? [:]
        let entry = entries[name]
        if entry == nil, let file { throw Failure("no theme \(name) in \(file.path); available: \(entries.keys.sorted().joined(separator: ", "))") }
        let dark = entry?.isDark ?? (name == "Night" || name == "dark")
        isDark = dark
        colors = LoomBasePalette.colors(dark: dark).merging(Self.desktop.mapValues { Ink(rgb: dark ? $0.1 : $0.0) }) { $1 }
        fonts = LoomBasePalette.fontSizes
        for (key, text) in entry?.colors ?? [:] {
            guard text.hasPrefix("#"), let value = UInt32(text.dropFirst(), radix: 16) else { throw Failure("bad color \(text) for \(key)") }
            colors[key] = text.count > 7 ? Ink(rgba: value) : Ink(rgb: value)
        }
        for (key, font) in entry?.fonts ?? [:] { fonts[key] = (CGFloat(font.size), font.weight) }
        for (key, source) in Self.derived where colors[key] == nil { colors[key] = colors[source] }
    }

    mutating func apply(tokens layers: [Value?]) {
        let base = self
        for case let .record(tokens)? in layers {
            for (name, value) in tokens {
                if let ref = value.asString.flatMap({ ColorRef(string: $0) }), let ink = base.resolve(ref) { colors[name] = ink }
            }
        }
    }

    func ink(_ ref: ColorRef?, _ fallback: String) -> Ink { ref.flatMap(resolve) ?? colors[fallback] ?? Ink(0, 0, 0) }
    func ink(_ ref: ColorRef?) -> Ink? { ref.flatMap(resolve) }

    func named(_ token: String) -> Ink? {
        if let known = colors[token] { return known }
        if ColorRef.derivedShade(token) == nil { Log.missing("color", token) }
        return nil
    }

    func literal(_ rgba: UInt32) -> Ink { Ink(rgba: rgba) }
    func faded(_ color: Ink, _ opacity: Double) -> Ink { color.faded(opacity) }
    func opaque(_ color: Ink, _ alpha: Double) -> Ink { color.opaque(alpha) }
    func shaded(_ color: Ink, _ factor: Double) -> Ink? { color.shaded(factor) }
    func mixed(_ from: Ink, _ to: Ink, _ fraction: Double) -> Ink? { from.mixed(to, fraction) }
    func mixedPremultiplied(_ from: Ink, _ to: Ink, _ fraction: Double) -> Ink? { from.mixedPremultiplied(to, fraction) }
    func mixedHSB(_ from: Ink, _ to: Ink, _ fraction: Double) -> Ink? { from.mixedHSB(to, fraction) }

    static let system = ".SystemUIFont"

    #if os(macOS) || os(Linux)
    private static let medium = 501.0
    #else
    private static let medium = 500.0
    #endif

    #if os(macOS)
    static let monospaced = "Menlo"
    static let serif = "Times New Roman"
    static let rounded = ".AppleSystemUIFontRounded"
    #elseif os(Windows)
    static let monospaced = "Consolas"
    static let serif = "Georgia"
    static let rounded = system
    #else
    static let monospaced = "DejaVu Sans Mono"
    static let serif = "DejaVu Serif"
    static let rounded = system
    #endif

    static func weight(_ name: String) -> Double {
        switch name {
        case "ultraLight": return 100
        case "thin": return 200
        case "light": return 300
        case "medium": return medium
        case "semibold": return 600
        case "bold": return 700
        case "heavy": return 800
        case "black": return 900
        default: return 400
        }
    }

    func face(_ spec: FontSpec) -> Face {
        let choice = LoomThemeFontChoice(spec, fontSizes: fonts)
        var face = Face(family: Self.system, size: Double(choice.size), weight: Self.weight(choice.weight))
        face.tabular = choice.face == .digits || choice.features?.contains("tnum") == true
        switch choice.design ?? (choice.face == .monospaced ? "monospaced" : nil) {
        case "monospaced": face.family = Self.monospaced
        case "serif": face.family = Self.serif
        case "rounded": face.family = Self.rounded
        default: break
        }
        return face
    }
}

enum Log {
    static var verbose = false
    static var record: ((String) -> Void)?
    private static var seen = Set<String>()

    static func missing(_ kind: String, _ name: String) {
        if verbose { note("missing \(kind): \(name)") }
    }

    static func note(_ text: String) {
        guard verbose, seen.insert(text).inserted else { return }
        warn(text)
    }

    static func warn(_ text: String) {
        record?(text)
        #if os(Windows)
        guard let handle = GetStdHandle(STD_ERROR_HANDLE), handle != INVALID_HANDLE_VALUE else { return }
        #endif
        try? FileHandle.standardError.write(contentsOf: Data(("LoomDesktop: " + text + "\n").utf8))
    }
}
