import XCTest

@testable import RellmCore

final class SVGDocumentTests: XCTestCase {
    private func prepare(_ svg: String) -> SVGDocument.Prepared? {
        SVGDocument.prepare(Data(svg.utf8)) { _, data in ("image/png", data) }
    }

    private func text(_ svg: String) throws -> String {
        String(decoding: try XCTUnwrap(prepare(svg)).data, as: UTF8.self)
    }

    /// GitHub's workflow badges: the words are in `<tspan>`s, which the app's first reader left out.
    func testAGitHubBadgeKeepsItsWords() throws {
        let badge = """
            <svg xmlns="http://www.w3.org/2000/svg" width="156" height="20"><g fill="none" font-family="&#39;DejaVu Sans&#39;,Verdana" font-size="11">
            <text fill="#FFFFFF">
              <tspan x="22.1981982" y="14">Server CI/CD &amp; more</tspan>
            </text></g></svg>
            """
        let prepared = try text(badge)
        XCTAssertTrue(prepared.hasPrefix(#"<svg height="20" width="156" xmlns="http://www.w3.org/2000/svg"><g fill="none" font-family="'DejaVu Sans',Verdana" font-size="11">"#), prepared)
        XCTAssertTrue(prepared.contains(#"<tspan x="22.1981982" y="14">Server CI/CD &amp; more</tspan>"#), prepared)
        XCTAssertEqual(prepare(badge)?.appliesFilters, true)
    }

    func testEmbeddedImagesAreReplaced() throws {
        var types: [String] = []
        let svg = """
            <svg><image xlink:href="data:image/svg+xml;base64,PHN2Zz48L3N2Zz4="/><image href='data:image/svg+xml,%3Csvg/%3E'/>\
            <image href="data:image/gif;base64,QUJD"/><a href="https://example.com"/></svg>
            """
        let prepared = try XCTUnwrap(
            SVGDocument.prepare(Data(svg.utf8)) { type, data in
                types.append("\(type) \(String(decoding: data, as: UTF8.self))")
                return type == "image/gif" ? nil : ("image/png", Data("png".utf8))
            })
        XCTAssertEqual(types, ["image/svg+xml <svg></svg>", "image/svg+xml <svg/>", "image/gif ABC"])
        XCTAssertEqual(
            String(decoding: prepared.data, as: UTF8.self),
            """
            <svg><image xlink:href="data:image/png;base64,cG5n"></image><image href="data:image/png;base64,cG5n"></image>\
            <image href=""></image><a href="https://example.com"></a></svg>
            """)
    }

    func testOnlySoManyEmbeddedImagesAreDrawn() throws {
        let images = String(repeating: #"<image href="data:image/png;base64,QUJD"/>"#, count: SVGDocument.maxEmbeddedImages + 5)
        XCTAssertEqual(try text("<svg>\(images)</svg>").components(separatedBy: #"href="""#).count - 1, 5)
    }

    /// However its address is spelled, an image inside the document is checked before it is handed over.
    func testAnEmbeddedImageCannotBeHidden() throws {
        let declared = #"<!DOCTYPE svg [<!ENTITY x "data:image/png;base64,QUJD">]>"#
        for hidden in [
            #"<svg><image href="&#100;ata:image/png;base64,QUJD"/></svg>"#, #"<svg><image xlink:href="data&#x3A;image/png;base64,QUJD"/></svg>"#,
            #"<svg><image href="&#10;DATA:image/png;base64,QUJD"/></svg>"#, #"<svg><image href="https://x.org/#data:image/png;base64,QUJD"/></svg>"#,
            declared + #"<svg><image href="&x;"/></svg>"#,
        ] {
            let prepared = SVGDocument.prepare(Data(hidden.utf8)) { _, _ in nil }
            XCTAssertFalse(String(decoding: try XCTUnwrap(prepared, hidden).data, as: UTF8.self).contains("QUJD"), hidden)
        }
        // Illustrator declares entities for its namespaces.
        XCTAssertTrue(try text(#"<!DOCTYPE svg [<!ENTITY ns "http://www.w3.org/2000/svg">]><svg xmlns="&ns;"/>"#).contains(#"xmlns="http://www.w3.org/2000/svg""#))
    }

    func testWhatIsWrittenReadsBackTheSame() throws {
        let svg = ##"<svg xmlns:xlink="http://www.w3.org/1999/xlink"><text a="1&#10;2 &quot;&lt;">a &lt;b&gt; &amp;amp; <![CDATA[<c>]]></text><use xlink:href="#d"/></svg>"##
        let once = try text(svg)
        XCTAssertEqual(
            once,
            ##"<svg xmlns:xlink="http://www.w3.org/1999/xlink"><text a="1&#10;2 &quot;&lt;">a &lt;b&gt; &amp;amp; &lt;c&gt;</text><use xlink:href="#d"></use></svg>"##)
        XCTAssertEqual(try text(once), once)
    }

    func testRefusesWhatIsNotSVG() {
        XCTAssertNil(prepare("<html></html>"))
        XCTAssertNil(prepare("not xml"))
        XCTAssertTrue(SVGDocument.looksLikeSVG(Data("<?xml version=\"1.0\"?><svg/>".utf8)))
        XCTAssertFalse(SVGDocument.looksLikeSVG(Data([0x89, 0x50, 0x4E, 0x47])))
    }

    func testCostlyDocumentsAreRefused() {
        XCTAssertNil(prepare("<svg>" + String(repeating: "<g/>", count: SVGDocument.maxElements) + "</svg>"))
        XCTAssertNil(
            prepare(
                "<svg>" + String(repeating: "<g>", count: SVGDocument.maxDepth) + String(repeating: "</g>", count: SVGDocument.maxDepth)
                    + "</svg>"))
        let long = String(repeating: "1 ", count: SVGDocument.maxPathBytes)
        XCTAssertNil(prepare("<svg><path d=\"\(long)\"/></svg>"))
        XCTAssertNil(prepare("<svg><polygon points=\"\(long)\"/></svg>"))
        // However many spans the text is cut into.
        let span = "<tspan>" + String(repeating: "a", count: 1000) + "</tspan>"
        XCTAssertNil(prepare("<svg><text>" + String(repeating: span, count: 20) + "</text></svg>"))
        XCTAssertNil(prepare("<svg><!--" + String(repeating: "x", count: SVGDocument.maxBytes) + "--></svg>"))
    }

    func testFiltersAreAppliedOnlyWhereTheirCostIsBounded() {
        let shadow = #"<filter id="f"><feDropShadow/></filter>"#
        let filtered = #"<rect filter="url(#f)"/>"#
        XCTAssertEqual(prepare("<svg>\(shadow)\(filtered)</svg>")?.appliesFilters, true)
        XCTAssertEqual(prepare("<svg>\(shadow)\(String(repeating: filtered, count: 9))</svg>")?.appliesFilters, false)
        XCTAssertEqual(prepare("<svg>\(shadow)\(filtered)<use href=\"#a\"/></svg>")?.appliesFilters, false)
        XCTAssertEqual(prepare("<svg><filter><feTurbulence/></filter>\(filtered)</svg>")?.appliesFilters, false)
        XCTAssertEqual(prepare("<svg><style>rect { filter: url(#f) }</style>\(shadow)</svg>")?.appliesFilters, false)
        XCTAssertEqual(prepare("<svg><style>rect { fil/**/ter: url(#f) }</style>\(shadow)</svg>")?.appliesFilters, false)
        XCTAssertEqual(prepare("<svg><style><![CDATA[rect { filter: blur(2px) }]]></style></svg>")?.appliesFilters, false)
    }

    func testEmbeddedFontsAreNotLoaded() throws {
        for rule in ["@Font-Face", "&#64;font-face", "@/**/font-face", "<![CDATA[@font-face]]>"] {
            let prepared = try text("<svg><style>\(rule) { src: url(data:font/woff2;base64,QUJD) }</style></svg>")
            XCTAssertTrue(prepared.contains("<style>@ignored-"), prepared)
        }
    }

    func testDataURIs() throws {
        let svg = try XCTUnwrap(SVGDocument.dataURI("data:image/svg+xml;base64,PHN2Zz48L3N2Zz4="))
        XCTAssertEqual(svg.mediaType, "image/svg+xml")
        XCTAssertEqual(String(decoding: svg.data, as: UTF8.self), "<svg></svg>")
        let plain = try XCTUnwrap(SVGDocument.dataURI("data:image/svg+xml;utf8,%3Csvg%2F%3E"))
        XCTAssertEqual(String(decoding: plain.data, as: UTF8.self), "<svg/>")
        XCTAssertNil(SVGDocument.dataURI("https://example.com/a.svg"))
    }
}
