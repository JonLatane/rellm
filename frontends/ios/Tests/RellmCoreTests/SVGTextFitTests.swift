import XCTest

@testable import RellmCore

final class SVGTextFitTests: XCTestCase {
    func testNoTextLengthLeavesTheTextAlone() {
        XCTAssertEqual(SVGTextFit.fit(natural: 50, target: nil, glyphs: 5, fontSize: 11, adjust: nil), .init(spacing: 0, stretch: 1))
    }

    func testTheDifferenceBecomesLetterSpacingNotWideGlyphs() {
        // A badge label drawn 4 pt short of its textLength over 8 gaps: half a point between letters, glyphs untouched.
        let fit = SVGTextFit.fit(natural: 60, target: 64, glyphs: 9, fontSize: 10, adjust: "spacing")
        XCTAssertEqual(fit.spacing, 0.5, accuracy: 1e-9)
        XCTAssertEqual(fit.stretch, 1, accuracy: 1e-9)
        XCTAssertEqual(SVGTextFit.fit(natural: 60, target: 64, glyphs: 9, fontSize: 10, adjust: nil), fit)
    }

    func testSpacingAndGlyphsStretches() {
        let fit = SVGTextFit.fit(natural: 50, target: 60, glyphs: 6, fontSize: 10, adjust: "spacingAndGlyphs")
        XCTAssertEqual(fit, .init(spacing: 0, stretch: 1.2))
    }

    func testAFaceTooUnlikeTheOneMeasuredTakesTheRestAsStretch() {
        // 40 pt short over 3 gaps would be 13 pt a gap; capped at 0.35 em, the glyphs make up the remainder.
        let fit = SVGTextFit.fit(natural: 20, target: 60, glyphs: 4, fontSize: 10, adjust: nil)
        XCTAssertEqual(fit.spacing, 3.5, accuracy: 1e-9)
        XCTAssertEqual(20 + 3.5 * 3, 30.5, accuracy: 1e-9)
        XCTAssertEqual(fit.stretch, 60 / 30.5, accuracy: 1e-9)
    }

    func testTooWideTextTightensWithinALimit() {
        let fit = SVGTextFit.fit(natural: 70, target: 60, glyphs: 6, fontSize: 10, adjust: nil)
        XCTAssertEqual(fit.spacing, -0.8, accuracy: 1e-9)
        XCTAssertEqual(fit.stretch, 60 / (70 - 0.8 * 5), accuracy: 1e-9)
    }

    func testASingleGlyphIsNotAdjusted() {
        XCTAssertEqual(SVGTextFit.fit(natural: 8, target: 12, glyphs: 1, fontSize: 10, adjust: nil), .init(spacing: 0, stretch: 1))
    }
}
