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
        for weight in [Font.Weight.regular, .medium, .semibold, .bold] {
            let name = AppTypeface.faceName(weight)
            guard let font = UIFont(name: name, size: 17) else {
                XCTFail("\(name) is not registered")
                continue
            }
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            XCTAssertTrue(CTFontGetGlyphsForCharacters(font as CTFont, chars, &glyphs, chars.count), "\(name) lacks Cyrillic glyphs")
        }
    }

    func testDisplayFaceIsRegisteredWithCyrillic() {
        AppTypeface.install()
        let russian = Array("АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюя".utf16)
        guard let font = UIFont(name: "\(AppTypeface.displayFamily)-Light", size: 34) else {
            return XCTFail("\(AppTypeface.displayFamily)-Light is not registered")
        }
        var glyphs = [CGGlyph](repeating: 0, count: russian.count)
        XCTAssertTrue(CTFontGetGlyphsForCharacters(font as CTFont, russian, &glyphs, russian.count))
    }

    func testWeightsMapToNearestFace() {
        XCTAssertEqual(AppTypeface.faceName(.light), "\(AppTypeface.family)-Medium")
        XCTAssertEqual(AppTypeface.faceName(.regular), "\(AppTypeface.family)-Medium")
        XCTAssertEqual(AppTypeface.faceName(.medium), "\(AppTypeface.family)-Medium")
        XCTAssertEqual(AppTypeface.faceName(.semibold), "\(AppTypeface.family)-SemiBold")
        XCTAssertEqual(AppTypeface.faceName(.black), "\(AppTypeface.family)-Bold")
    }

    func testLicenceShipsWithTheFont() {
        XCTAssertNotNil(Bundle.main.url(forResource: "\(AppTypeface.family)-OFL", withExtension: "txt"))
        XCTAssertNotNil(Bundle.main.url(forResource: "\(AppTypeface.displayFamily)-OFL", withExtension: "txt"))
    }
}
