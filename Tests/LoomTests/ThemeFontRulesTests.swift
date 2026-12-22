import Foundation
import XCTest
@testable import LoomCore

final class ThemeFontRulesTests: XCTestCase {
    private func choice(_ spec: FontSpec, _ sizes: [String: (CGFloat, String)] = LoomBasePalette.fontSizes) -> LoomThemeFontChoice {
        LoomThemeFontChoice(spec, fontSizes: sizes)
    }

    func testAStyleGivesTheSizeAndWeightAndTheSpecOverridesThem() {
        let title = choice(FontSpec(style: "title"))
        XCTAssertEqual(title.size, 20)
        XCTAssertEqual(title.weight, "semibold")
        XCTAssertEqual(choice(FontSpec(style: "title", size: 9, weight: "light")).size, 9)
        XCTAssertEqual(choice(FontSpec(style: "title", size: 9, weight: "light")).weight, "light")
        for unknown in [FontSpec(), FontSpec(style: "nope")] {
            XCTAssertEqual(choice(unknown).size, 13)
            XCTAssertEqual(choice(unknown).weight, "regular")
        }
        XCTAssertEqual(choice(FontSpec(style: "nope"), ["body": (17, "bold")]).size, 17)
        XCTAssertEqual(choice(FontSpec(), [:]).size, 13)
    }

    func testSizesStayBetweenOneAndTwoHundredPoints() {
        for (size, expected) in [(0, 1), (-5, 1), (500, 200), (.infinity, 200), (33.5, 33.5)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(choice(FontSpec(size: size)).size, expected)
        }
    }

    func testDigitsWinOverMonospacedAndTheHostFace() {
        let host = FontSpec.designCode(.string("app")), rounded = FontSpec.designCode(.string("rounded"))
        XCTAssertEqual(choice(FontSpec()).face, .text)
        XCTAssertEqual(choice(FontSpec(monospaced: true, digits: true, design: host)).face, .digits)
        XCTAssertEqual(choice(FontSpec(monospaced: true, design: host)).face, .monospaced)
        XCTAssertEqual(choice(FontSpec(monospaced: false, digits: false, design: host)).face, .host)
        XCTAssertNil(choice(FontSpec(design: host)).design)
        XCTAssertEqual(choice(FontSpec(design: rounded)).face, .text)
        XCTAssertEqual(choice(FontSpec(digits: true, design: rounded)).design, "rounded")
        XCTAssertEqual(choice(FontSpec(features: "tnum")).features, "tnum")
    }

    func testAHostFontIsUsedOnlyForAPlainStyleOfItsSize() {
        let fonts: [String: CGFloat] = ["body": 13, "body.bold": 14]
        func font(_ spec: FontSpec) -> CGFloat? { spec.hostFont(in: fonts) { $0 } }
        XCTAssertEqual(font(FontSpec(style: "body")), 13)
        XCTAssertEqual(font(FontSpec(style: "body", size: 13)), 13)
        XCTAssertNil(font(FontSpec(style: "body", size: 15)))
        XCTAssertEqual(font(FontSpec(style: "body", weight: "bold")), 14)
        XCTAssertEqual(font(FontSpec(style: "body", size: 13, weight: "bold")), 13)
        XCTAssertEqual(font(FontSpec(style: "body", weight: "light")), 13)
        XCTAssertNil(font(FontSpec()))
        XCTAssertNil(font(FontSpec(style: "title")))
        for styled in [FontSpec(style: "body", monospaced: true), FontSpec(style: "body", digits: true), FontSpec(style: "body", design: 2), FontSpec(style: "body", features: "tnum")] {
            XCTAssertNil(font(styled))
        }
    }

    func testPostScriptNamesTakeTheHeaviestFaceThatFits() {
        let styles = [(300, "Light"), (400, "Regular"), (600, "Bold")]
        func name(_ weight: Int, italic: Bool = false) -> String { LoomFontFaceName.postScript("Face", styles: styles, weight: weight, italic: italic) }
        XCTAssertEqual(name(300), "Face-Light")
        XCTAssertEqual(name(500), "Face-Regular")
        XCTAssertEqual(name(900), "Face-Bold")
        XCTAssertEqual(name(100), "Face-Regular")
        XCTAssertEqual(name(400, italic: true), "Face-Italic")
        XCTAssertEqual(name(700, italic: true), "Face-BoldItalic")
        XCTAssertEqual(LoomFontFaceName.postScript("Courier", styles: [(0, "")], weight: 1, italic: false), "Courier")
    }

    func testTheIdentityFollowsEveryPartOfTheThemeButNotTheOrder() {
        func identity(_ names: [String] = ["a", "b", "c"], sizes: [String: (CGFloat, String)] = ["body": (13, "regular")], fonts: [String: Int] = [:], dark: Bool = false,
                      filter: LoomColorFilter? = nil, family: String? = nil, blue: Double = 0) -> Int {
            var colors: [String: LoomRGBA] = [:]
            for name in names { colors[name] = LoomRGBA(0, 0, name == "a" ? blue : 1) }
            return LoomThemeIdentity.of(colors: colors, fontSizes: sizes, fonts: fonts, isDark: dark, filter: filter, family: family) { $1.combine($0) }
        }
        XCTAssertEqual(identity(), identity(["c", "a", "b"]))
        let all = [identity(), identity(["a", "b"]), identity(blue: 0.5), identity(sizes: ["body": (14, "regular")]), identity(sizes: ["body": (13, "bold")]), identity(fonts: ["body": 1]),
                   identity(dark: true), identity(filter: LoomColorFilter(saturation: 0)), identity(family: "serif")]
        XCTAssertEqual(Set(all).count, all.count)
    }

    func testFontSizesCompareByStyleSizeAndWeight() {
        let base: [String: (CGFloat, String)] = ["body": (13, "regular"), "title": (20, "bold")]
        XCTAssertTrue(LoomThemeIdentity.sameFontSizes(base, ["title": (20, "bold"), "body": (13, "regular")]))
        XCTAssertFalse(LoomThemeIdentity.sameFontSizes(base, ["body": (13, "regular")]))
        XCTAssertFalse(LoomThemeIdentity.sameFontSizes(base, ["body": (13, "regular"), "title": (20, "semibold")]))
        XCTAssertFalse(LoomThemeIdentity.sameFontSizes(base, ["body": (12, "regular"), "title": (20, "bold")]))
        XCTAssertFalse(LoomThemeIdentity.sameFontSizes(base, ["body": (13, "regular"), "caption": (20, "bold")]))
    }
}
