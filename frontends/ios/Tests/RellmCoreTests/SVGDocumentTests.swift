import XCTest

@testable import RellmCore

final class SVGDocumentTests: XCTestCase {
    private let badge = """
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="104" height="20" role="img" aria-label="license: MIT">\
        <title>license: MIT</title><linearGradient id="s" x2="0" y2="100%"><stop offset="0" stop-color="#bbb" stop-opacity=".1"/><stop offset="1" stop-opacity=".1"/></linearGradient>\
        <clipPath id="r"><rect width="104" height="20" rx="3" fill="#fff"/></clipPath>\
        <g clip-path="url(#r)"><rect width="51" height="20" fill="#555"/><rect x="51" width="53" height="20" fill="#97ca00"/><rect width="104" height="20" fill="url(#s)"/></g>\
        <g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="110"><text x="265" y="140" transform="scale(.1)" fill="#fff" textLength="410">license</text>\
        <image x="5" y="3" width="14" height="14" xlink:href="data:image/svg+xml;base64,PHN2Zz48L3N2Zz4="/></g></svg>
        """

    func testReadsABadge() throws {
        let root = try XCTUnwrap(SVGDocument.parse(Data(badge.utf8)))
        XCTAssertEqual(root.name, "svg")
        XCTAssertEqual(root["width"], "104")
        XCTAssertEqual(root.children.map(\.name), ["title", "linearGradient", "clipPath", "g", "g"])
        let ids = root.elementsByID()
        XCTAssertEqual(ids["s"]?.children.count, 2)
        XCTAssertEqual(ids["r"]?.children.first?["rx"], "3")
        let text = try XCTUnwrap(root.children[4].children.first)
        XCTAssertEqual(text.name, "text")
        XCTAssertEqual(text.text, "license")
        // `xlink:href` reads as `href`.
        XCTAssertEqual(root.children[4].children[1]["href"]?.hasPrefix("data:image/svg+xml"), true)
    }

    func testRefusesWhatIsNotSVG() {
        XCTAssertNil(SVGDocument.parse(Data("<html></html>".utf8)))
        XCTAssertNil(SVGDocument.parse(Data("not xml".utf8)))
        XCTAssertTrue(SVGDocument.looksLikeSVG(Data(badge.utf8)))
        XCTAssertFalse(SVGDocument.looksLikeSVG(Data([0x89, 0x50, 0x4E, 0x47])))
    }

    func testStyleAttributeWinsOverAttributes() throws {
        let root = try XCTUnwrap(SVGDocument.parse(Data(#"<svg><rect fill="red" style="fill:#00ff00; opacity: .5"/></svg>"#.utf8)))
        XCTAssertEqual(root.children[0]["fill"], "#00ff00")
        XCTAssertEqual(root.children[0]["opacity"], ".5")
    }

    func testLengthsAndPaints() {
        XCTAssertEqual(SVGDocument.length("14px"), 14)
        XCTAssertEqual(SVGDocument.length("50%", reference: 200), 100)
        XCTAssertNil(SVGDocument.length("auto"))
        XCTAssertEqual(SVGDocument.numbers("0 0,104 20"), [0, 0, 104, 20])
        XCTAssertEqual(SVGDocument.paint("none"), SVGDocument.Paint.none)
        XCTAssertEqual(SVGDocument.paint("url(#s)"), .reference("s"))
        XCTAssertEqual(SVGDocument.paint("#fff"), .color(.init(red: 1, green: 1, blue: 1)))
        XCTAssertEqual(SVGDocument.paint("#97ca00"), .color(.init(red: 151.0 / 255, green: 202.0 / 255, blue: 0)))
        XCTAssertEqual(SVGDocument.paint("rgb(255, 0, 0)"), .color(.init(red: 1, green: 0, blue: 0)))
        XCTAssertNil(SVGDocument.paint("no-such-color"))
    }

    func testTransforms() {
        XCTAssertEqual(SVGDocument.transform("scale(.1)"), [0.1, 0, 0, 0.1, 0, 0])
        XCTAssertEqual(SVGDocument.transform("translate(5 3)"), [1, 0, 0, 1, 5, 3])
        // Applied left to right: translate, then scale (so the translation is scaled too).
        XCTAssertEqual(SVGDocument.transform("scale(2) translate(5 3)"), [2, 0, 0, 2, 10, 6])
        XCTAssertEqual(SVGDocument.transform(nil), [1, 0, 0, 1, 0, 0])
    }

    func testDataURIs() throws {
        let svg = try XCTUnwrap(SVGDocument.dataURI("data:image/svg+xml;base64,PHN2Zz48L3N2Zz4="))
        XCTAssertEqual(svg.mediaType, "image/svg+xml")
        XCTAssertEqual(String(decoding: svg.data, as: UTF8.self), "<svg></svg>")
        let plain = try XCTUnwrap(SVGDocument.dataURI("data:image/svg+xml,%3Csvg%2F%3E"))
        XCTAssertEqual(String(decoding: plain.data, as: UTF8.self), "<svg/>")
        XCTAssertNil(SVGDocument.dataURI("https://example.com/a.svg"))
    }

    func testMalformedColorsAreRefusedNotTrapped() {
        XCTAssertNil(SVGDocument.color("rgb)1,2,3("))
        XCTAssertNil(SVGDocument.color("rgb(1,2"))
        XCTAssertNil(SVGDocument.color("rgb(1,2)"))
        XCTAssertEqual(SVGDocument.color("rgb(0, 128, 255)"), .init(red: 0, green: 128.0 / 255, blue: 1))
        XCTAssertNil(SVGDocument.paint("url)#a("))
    }

    func testReferenceIDsKeepTheirCase() throws {
        XCTAssertEqual(SVGDocument.paint("url(#MyGradient)"), .reference("MyGradient"))
        let root = try XCTUnwrap(SVGDocument.parse(Data(#"<svg><linearGradient id="MyGradient"/></svg>"#.utf8)))
        XCTAssertNotNil(root.elementsByID()["MyGradient"])
    }

    func testTooBigOrTooDeepDocumentsAreRefused() {
        let many = "<svg>" + String(repeating: "<rect/>", count: SVGDocument.maxElements + 1) + "</svg>"
        XCTAssertNil(SVGDocument.parse(Data(many.utf8)))
        let deep = "<svg>" + String(repeating: "<g>", count: SVGDocument.maxDepth + 1) + String(repeating: "</g>", count: SVGDocument.maxDepth + 1) + "</svg>"
        XCTAssertNil(SVGDocument.parse(Data(deep.utf8)))
        let bigPath = "<svg><path d=\"" + String(repeating: "M0 0 ", count: SVGDocument.maxPathBytes) + "\"/></svg>"
        XCTAssertNil(SVGDocument.parse(Data(bigPath.utf8)))
        XCTAssertNil(SVGDocument.parse(Data(repeating: 0x20, count: SVGDocument.maxBytes + 1)))
        XCTAssertNotNil(SVGDocument.parse(Data("<svg><g><rect/></g></svg>".utf8)))
    }

    func testPointsAndTextAreBounded() throws {
        let points = "<svg><polygon points=\"" + String(repeating: "0,0 ", count: SVGDocument.maxPathBytes) + "\"/></svg>"
        XCTAssertNil(SVGDocument.parse(Data(points.utf8)))
        let label = String(repeating: "x", count: SVGDocument.maxTextBytes * 3)
        let root = try XCTUnwrap(SVGDocument.parse(Data("<svg><text>\(label)</text></svg>".utf8)))
        XCTAssertLessThanOrEqual(root.children[0].text.utf8.count, SVGDocument.maxTextBytes)
    }
}
