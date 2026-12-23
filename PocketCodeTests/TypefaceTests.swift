import CoreText
import SwiftUI
import UIKit
import XCTest
@testable import PocketCode

/// The bundled main face is registered, has every Russian letter in every weight and ships its licence.
final class TypefaceTests: XCTestCase {
    private let letters = "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюяІіЇїЄєҐґЎў«»—–…№₽"

    func testEveryWeightIsRegisteredWithCyrillic() {
        AppTypeface.install()
        let chars = Array(letters.utf16)
        for weight in [Font.Weight.light, .regular, .medium, .semibold, .bold] {
            let name = AppTypeface.faceName(weight)
            guard let font = UIFont(name: name, size: 17) else {
                XCTFail("\(name) is not registered")
                continue
            }
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            XCTAssertTrue(CTFontGetGlyphsForCharacters(font as CTFont, chars, &glyphs, chars.count), "\(name) lacks Cyrillic glyphs")
        }
    }

    func testWeightsMapToNearestFace() {
        XCTAssertEqual(AppTypeface.faceName(.thin), "\(AppTypeface.family)-Light")
        XCTAssertEqual(AppTypeface.faceName(.regular), "\(AppTypeface.family)-Regular")
        XCTAssertEqual(AppTypeface.faceName(.semibold), "\(AppTypeface.family)-SemiBold")
        XCTAssertEqual(AppTypeface.faceName(.black), "\(AppTypeface.family)-Bold")
    }

    func testLicenceShipsWithTheFont() {
        XCTAssertNotNil(Bundle.main.url(forResource: "\(AppTypeface.family)-OFL", withExtension: "txt"))
    }
}
