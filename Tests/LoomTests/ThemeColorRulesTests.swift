import Foundation
import XCTest
@testable import LoomCore

final class ThemeColorRulesTests: XCTestCase {
    private struct Palette: LoomColorResolver {
        var colors: [String: LoomRGBA] = ["accent": LoomRGBA(rgb: 0xff8000), "white": LoomRGBA(rgb: 0xffffff), "glass": LoomRGBA(rgb: 0x336699, 0.4), "clear": .clear]
        var isDark = false
        var filter: LoomColorFilter?

        func named(_ token: String) -> LoomRGBA? { colors[token] }
        func literal(_ rgba: UInt32) -> LoomRGBA { filter?.apply(LoomRGBA(rgba: rgba)) ?? LoomRGBA(rgba: rgba) }
        func faded(_ color: LoomRGBA, _ opacity: Double) -> LoomRGBA { color.faded(opacity) }
        func opaque(_ color: LoomRGBA, _ alpha: Double) -> LoomRGBA { color.opaque(alpha) }
        func shaded(_ color: LoomRGBA, _ factor: Double) -> LoomRGBA? { color.shaded(factor) }
        func mixed(_ from: LoomRGBA, _ to: LoomRGBA, _ fraction: Double) -> LoomRGBA? { from.mixed(to, fraction) }
        func mixedPremultiplied(_ from: LoomRGBA, _ to: LoomRGBA, _ fraction: Double) -> LoomRGBA? { from.mixedPremultiplied(to, fraction) }
        func mixedHSB(_ from: LoomRGBA, _ to: LoomRGBA, _ fraction: Double) -> LoomRGBA? { from.mixedHSB(to, fraction) }

        func hex(_ text: String) -> String? {
            ColorRef(string: text).flatMap(resolve).map { ColorRef.hex($0.packed) }
        }
    }

    private var samples: [LoomRGBA] {
        let steps: [UInt32] = [0, 0x3f, 0x80, 0xc1, 0xff]
        return steps.flatMap { r in steps.flatMap { g in steps.map { b in LoomRGBA(rgb: r << 16 | g << 8 | b, 0.7) } } }
    }

    private func assertClose(_ a: LoomRGBA, _ b: LoomRGBA, _ message: String = "", line: UInt = #line) {
        for (x, y) in zip(a.components, b.components) { XCTAssertEqual(x, y, accuracy: 1e-12, message, line: line) }
    }

    func testTokensLiteralsAndOpacityResolve() {
        let palette = Palette()
        XCTAssertEqual(palette.hex("accent"), "#ff8000ff")
        XCTAssertEqual(palette.hex("#11223344"), "#11223344")
        XCTAssertEqual(palette.hex("accent@0.5"), "#ff800080")
        XCTAssertEqual(palette.hex("glass@0.5"), "#33669933")
        XCTAssertEqual(palette.hex("glass@=1"), "#336699ff")
        XCTAssertNil(palette.hex("missing"))
        XCTAssertNil(palette.hex("missing@0.5"))
        XCTAssertNil(palette.hex("accent+missing~0.5"))
        XCTAssertNil(palette.hex("mix(missing,accent,0.5)"))
        XCTAssertNil(palette.hex("mixhsb(accent,missing,0.5)"))
    }

    func testPairsFollowTheAppearance() {
        var palette = Palette()
        XCTAssertEqual(palette.hex("accent|white@0.5"), "#ff8000ff")
        palette.isDark = true
        XCTAssertEqual(palette.hex("accent|white@0.5"), "#ffffff80")
    }

    func testDarkerAndLighterTokensAreDerivedUnlessThePaletteNamesThem() {
        var palette = Palette()
        XCTAssertEqual(palette.hex("accent.darker"), "#d96d00ff")
        XCTAssertEqual(palette.hex("accent.darker"), palette.hex("accent*0.85"))
        XCTAssertEqual(palette.hex("glass.lighter"), "#3b75b066")
        XCTAssertEqual(palette.hex("glass.lighter"), palette.hex("glass*1.15"))
        XCTAssertNil(palette.hex("missing.darker"))
        XCTAssertNil(palette.hex("accent.darker.darker"))
        palette.colors["accent.darker"] = LoomRGBA(rgb: 0x010203)
        XCTAssertEqual(palette.hex("accent.darker"), "#010203ff")
    }

    func testMixingWithATransparentColourKeepsItsHue() {
        let palette = Palette()
        XCTAssertEqual(palette.hex("accent+clear~0.5"), "#ff800080")
        XCTAssertEqual(palette.hex("accent+white~0.2"), "#ff9933ff")
        XCTAssertEqual(palette.hex("mix(accent,white,0.2)"), "#ff9933ff")
        XCTAssertEqual(palette.hex("mix(accent,clear,0.2)"), "#cc6600cc")
        XCTAssertEqual(LoomRGBA.clear.mixedPremultiplied(.clear, 0.5), .clear)
    }

    func testHueMixTakesTheShorterArc() {
        let red = LoomRGBA(rgb: 0xff0000), blue = LoomRGBA(rgb: 0x0000ff), green = LoomRGBA(rgb: 0x00ff00, 0.5)
        assertClose(red.mixedHSB(blue, 0.5), LoomRGBA(1, 0, 1))
        assertClose(blue.mixedHSB(red, 0.5), LoomRGBA(1, 0, 1))
        assertClose(red.mixedHSB(green, 0.5), LoomRGBA(1, 1, 0, 0.75))
        for color in samples {
            assertClose(color.mixedHSB(red, 0), color)
            assertClose(red.mixedHSB(color, 1), color)
        }
    }

    func testHueSaturationAndBrightnessReadBack() {
        XCTAssertEqual(LoomRGBA(rgb: 0x808080).hsb.s, 0)
        XCTAssertEqual(LoomRGBA(rgb: 0xff00ff).hsb.h, 5.0 / 6, accuracy: 1e-15)
        for color in samples {
            let parts = color.hsb
            XCTAssertTrue((0..<1).contains(parts.h))
            assertClose(LoomRGBA(h: parts.h, s: parts.s, v: parts.b, a: color.a), color)
        }
    }

    func testAHueThatIsNotFiniteIsRed() {
        for hue in [Double.nan, .infinity, -.infinity, -1e300] {
            XCTAssertEqual(LoomRGBA(h: hue, s: 1, v: 1, a: 0.5), LoomRGBA(1, 0, 0, 0.5))
        }
    }

    func testShadesScaleOnlyTheBrightness() {
        for color in samples {
            for factor in [0, 0.5, 0.85, 1.15, 4] {
                let parts = color.hsb
                assertClose(color.shaded(factor), LoomRGBA(h: parts.h, s: parts.s, v: min(1, parts.b * factor), a: color.a), "\(color) \(factor)")
            }
        }
    }

    func testTheFilterChangesLiteralsAndLeavesTokens() {
        var palette = Palette()
        palette.filter = LoomColorFilter(saturation: 0)
        XCTAssertEqual(palette.hex("#ff0000"), "#4c4c4cff")
        XCTAssertEqual(palette.hex("#00ff0080"), "#96969680")
        XCTAssertEqual(palette.hex("accent"), "#ff8000ff")
        XCTAssertEqual(LoomColorFilter(saturation: 0, tint: 0xff00ff00).apply(LoomRGBA(rgb: 0xffffff)).packed, 0x00ff00ff)
        XCTAssertEqual(LoomColorFilter(saturation: 0, tint: 0xff00ff00), LoomColorFilter(saturation: -3, tint: 0x00ff00))
        for identity in [LoomColorFilter(), LoomColorFilter(saturation: .nan), LoomColorFilter(saturation: 7)] {
            XCTAssertTrue(identity.isIdentity)
            for color in samples { XCTAssertEqual(identity.apply(color), color) }
        }
    }

    func testPackingRoundsAndClamps() {
        for value: UInt32 in [0, 0x01020304, 0x7f80ff00, .max] { XCTAssertEqual(LoomRGBA(rgba: value).packed, value) }
        XCTAssertEqual(LoomRGBA(-1, 2, 0.5, .infinity).packed, 0x00ff80ff)
    }

    func testBothBasePalettesNameTheSameTokens() {
        let light = LoomBasePalette.colors(dark: false), dark = LoomBasePalette.colors(dark: true)
        XCTAssertEqual(Set(light.keys), Set(dark.keys))
        XCTAssertEqual(light.count, 25)
        XCTAssertEqual(light["accent"]?.packed, 0x2481ccff)
        XCTAssertEqual(dark["accent"]?.packed, 0x3e88f7ff)
        XCTAssertEqual(light["overlay"], LoomRGBA(0, 0, 0, 0.4))
        XCTAssertEqual(dark["overlay"], LoomRGBA(0, 0, 0, 0.6))
        XCTAssertEqual(light["clear"], .clear)
    }
}
