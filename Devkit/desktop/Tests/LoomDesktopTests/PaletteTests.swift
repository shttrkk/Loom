@testable import LoomDesktop
import LoomCore
import XCTest

final class PaletteTests: XCTestCase {
    private func color(_ text: String, in palette: Palette) -> UInt32? { palette.ink(ColorRef(string: text))?.packed }

    func testMixingWithATransparentTokenKeepsTheHue() throws {
        let palette = try Palette(file: nil, name: "Day")
        XCTAssertEqual(color("accent+clear~0.5", in: palette), 0x2481cc80)
        XCTAssertEqual(color("accent+white~0.2", in: palette), 0x509ad6ff)
        XCTAssertEqual(color("#2481cc+#00000000~0.5", in: palette), 0x2481cc80)
    }

    func testDesktopColoursReplaceTheBasePalette() throws {
        let day = try Palette(file: nil, name: "Day"), night = try Palette(file: nil, name: "Night")
        XCTAssertEqual(color("background", in: day), 0xefeff3ff)
        XCTAssertEqual(color("card", in: day), 0xffffffff)
        XCTAssertEqual(color("background", in: night), 0x1c1c1eff)
        XCTAssertEqual(color("overlay", in: night), 0x00000099)
        XCTAssertEqual(color("chatName", in: night), color("text", in: night))
        XCTAssertNil(color("missing.darker", in: day))
        XCTAssertEqual(day.face(FontSpec(style: "title")).size, 20)
        XCTAssertEqual(day.face(FontSpec(size: 900)).size, 200)
    }
}
