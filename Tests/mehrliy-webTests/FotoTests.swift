import AppKit
import XCTest
@testable import mehrliy_web

/// Bildschirmfotos. Alles ohne Netz; die Seiten stehen als HTML hier. Dateien werden nie in „Downloads/Mehrliy Web“ geschrieben.
@MainActor
final class FotoTests: XCTestCase {
    private let filler = String(repeating: "Der Tee zieht acht Minuten. ", count: 15)

    private func bild(_ data: Data?) throws -> NSBitmapImageRep {
        try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(data)))
    }

    func testPhotoIsAPNGOfTheExpectedWidthAndNotOneColour() async throws {
        let html = "<html><body style='margin:0;background:#fff'><div style='height:900px;background:linear-gradient(red,blue)'></div><p>\(filler)</p></body></html>"
        let seite = try await WebPageReader.photo(html: html)
        XCTAssertEqual(Array(try XCTUnwrap(seite.picture).prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let rep = try bild(seite.picture)
        XCTAssertEqual(rep.pixelsWide, 1280)
        XCTAssertGreaterThan(rep.pixelsHigh, 100)
        XCTAssertNotEqual(rep.colorAt(x: 10, y: 10), rep.colorAt(x: 10, y: 800))
    }

    func testPhotoShowsImages() async throws {
        // Ein rotes Quadrat als eingebettetes Bild. Das Lesen lädt Bilder nicht, das Foto schon.
        let quadrat = NSImage(size: NSSize(width: 400, height: 400))
        quadrat.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 400, height: 400).fill()
        quadrat.unlockFocus()
        let roh = try bild(quadrat.tiffRepresentation)
        let png = try XCTUnwrap(roh.representation(using: .png, properties: [:]))
        let html = "<html><body style='margin:0'><img src='data:image/png;base64,\(png.base64EncodedString())' width='400' height='400'><p>\(filler)</p></body></html>"
        let rep = try bild(try await WebPageReader.photo(html: html).picture)
        let farbe = try XCTUnwrap(rep.colorAt(x: 50, y: 50))
        XCTAssertGreaterThan(farbe.redComponent, 0.8)
        XCTAssertLessThan(farbe.blueComponent, 0.2)
    }

    func testAVeryLongPageIsCutAt8000Points() async throws {
        let html = "<html><body style='margin:0'><div style='height:9000px;background:#eee'></div><p>\(filler)</p></body></html>"
        let seite = try await WebPageReader.photo(html: html)
        XCTAssertEqual(try bild(seite.picture).pixelsHigh, WebPageReader.maxPictureHeight)
        XCTAssertTrue(seite.notes.contains { $0.contains("abgeschnitten") })
    }

    func testAShortPageIsNotPaddedToTheWindowHeight() async throws {
        let html = "<html><body style='margin:0'><p>\(filler)</p></body></html>"
        let rep = try bild(try await WebPageReader.photo(html: html).picture)
        XCTAssertLessThanOrEqual(rep.pixelsHigh, 600)
    }

    func testAPageWithoutTextGivesAPhotoWhileReadingStillSaysSo() async throws {
        let html = "<html><body style='margin:0'><div style='height:500px;background:#336699'></div></body></html>"
        let seite = try await WebPageReader.photo(html: html)
        XCTAssertNotNil(seite.picture)
        do {
            _ = try await WebPageReader.read(html: html)
            XCTFail("Beim Lesen muss die Meldung bleiben")
        } catch {
            XCTAssertEqual(error as? WebPageError, .empty)
        }
    }

    func testFileNameIsOursAndHasNoPathCharacters() {
        let name = Foto.dateiname("../../evil:x/y")
        XCTAssertEqual(name.filter { "/\\:".contains($0) }, "")
        XCTAssertTrue(name.hasPrefix("evilxy "), name)
        XCTAssertTrue(name.hasSuffix(".png"))
        XCTAssertEqual(Foto.dateiname("", zeit: Date(timeIntervalSince1970: 0)).hasPrefix("seite "), true)
    }

    func testAHomeNetworkAddressIsRefusedBeforeAnythingIsSaved() async throws {
        let ordner = FileManager.default.temporaryDirectory.appendingPathComponent("foto-test-\(UUID().uuidString)", isDirectory: true)
        let bericht = await Foto.mache("http://127.0.0.1/", in: ordner)
        XCTAssertFalse(bericht.ok)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ordner.path))
    }
}
