import XCTest
@testable import mehrliy_web

/// Ohne Internet: Die Seiten sind nachgestellt, der Leser ist austauschbar.
@MainActor
final class WebsiteTests: XCTestCase {
    private func seite(_ url: String, links: [String] = [], text: String = "Ein Text auf dieser Seite.") -> WebPage {
        WebPage(url: URL(string: url)!, title: "Titel", text: text, links: links)
    }

    /// Liest von `start` aus. Adressen, die im Netz fehlen, sind nicht lesbar.
    private func lies(_ start: String, grenze: Int = 10, netz: [String: Result<WebPage, WebPageError>], jetzt: () -> Date = { Date() }) async -> (Website.Bericht, [String], [String]) {
        var abrufe: [String] = [], ausgaben: [String] = []
        let bericht = await Website.lies(start, grenze: grenze, mitLinks: false, jetzt: jetzt, lesen: { adresse, _ in
            abrufe.append(adresse)
            switch netz[adresse] {
            case .success(let seite)?: return seite
            case .failure(let fehler)?: throw fehler
            case nil: throw WebPageError.hostNotFound
            }
        }, ausgeben: { ausgaben.append($0) })
        return (bericht, abrufe, ausgaben)
    }

    func testItStaysOnTheHostAndInTheFolder() async {
        let start = "https://example.com/gg/"
        let netz: [String: Result<WebPage, WebPageError>] = [
            start: .success(seite(start, links: ["https://example.com/gg/a.html", "https://example.com/gg/b/c.html", "https://example.com/other.html",
                                                 "https://other.de/gg/x.html", "https://example.com/gg2/d.html", "https://example.com/"])),
            "https://example.com/gg/a.html": .success(seite("https://example.com/gg/a.html")),
            "https://example.com/gg/b/c.html": .success(seite("https://example.com/gg/b/c.html")),
        ]
        let (bericht, abrufe, ausgaben) = await lies(start, netz: netz)
        XCTAssertEqual(abrufe, [start, "https://example.com/gg/a.html", "https://example.com/gg/b/c.html"])
        XCTAssertEqual(ausgaben.count, 3)
        XCTAssertEqual(bericht.gelesen, 3)
        XCTAssertTrue(bericht.ok)
        XCTAssertNil(bericht.anhalten)
    }

    func testTheLimitIsKept() async {
        let start = "https://example.com/"
        let links = (1...5).map { "https://example.com/a\($0).html" }
        let netz: [String: Result<WebPage, WebPageError>] = Dictionary(uniqueKeysWithValues: [(start, .success(seite(start, links: links)))] +
            links.map { ($0, .success(seite($0))) })
        let (bericht, abrufe, ausgaben) = await lies(start, grenze: 3, netz: netz)
        XCTAssertEqual(abrufe.count, 3)
        XCTAssertEqual(ausgaben.count, 3)
        XCTAssertEqual(bericht.offen, 3)
        XCTAssertNotNil(bericht.anhalten)
    }

    func testFragmentsAndDuplicatesAreReadOnce() async {
        let start = "https://example.com/gg/"
        let a = "https://example.com/gg/a.html"
        let netz: [String: Result<WebPage, WebPageError>] = [
            start: .success(seite(start, links: [a + "#oben", a + "#unten", a, start + "#anfang"])),
            a: .success(seite(a)),
        ]
        let (_, abrufe, _) = await lies(start, netz: netz)
        XCTAssertEqual(abrufe, [start, a])
    }

    func testARedirectOutsideIsNotPrintedAndNotFollowed() async {
        let start = "https://example.com/gg/"
        let a = "https://example.com/gg/a.html"
        let netz: [String: Result<WebPage, WebPageError>] = [
            start: .success(seite(start, links: [a])),
            a: .success(WebPage(url: URL(string: "https://evil.example.net/x")!, title: "Fremd", text: "Fremder Text.", links: ["https://example.com/gg/b.html"])),
        ]
        let (bericht, abrufe, ausgaben) = await lies(start, netz: netz)
        XCTAssertEqual(abrufe, [start, a])
        XCTAssertEqual(ausgaben.count, 1)
        XCTAssertEqual(bericht.ausserhalb, 1)
    }

    func testARateLimitStopsAtOnce() async {
        let start = "https://example.com/"
        let netz: [String: Result<WebPage, WebPageError>] = [
            start: .success(seite(start, links: ["https://example.com/a", "https://example.com/b", "https://example.com/c"])),
            "https://example.com/a": .failure(.refusesReaders),
        ]
        let (bericht, abrufe, _) = await lies(start, netz: netz)
        XCTAssertEqual(abrufe, [start, "https://example.com/a"])
        XCTAssertEqual(bericht.nichtLesbar.count, 1)
        XCTAssertNotNil(bericht.anhalten)
        XCTAssertTrue(bericht.ok)
    }

    func testThreeFailuresInARowStop() async {
        let start = "https://example.com/"
        let links = (1...5).map { "https://example.com/a\($0)" }
        let netz: [String: Result<WebPage, WebPageError>] = Dictionary(uniqueKeysWithValues: [(start, .success(seite(start, links: links)))] +
            links.map { ($0, .failure(.hostNotFound)) })
        let (bericht, abrufe, _) = await lies(start, netz: netz)
        XCTAssertEqual(abrufe.count, 4)
        XCTAssertEqual(bericht.nichtLesbar.count, 3)
        XCTAssertEqual(bericht.anhalten, "Drei Seiten hintereinander nicht lesbar.")
    }

    func testAnUnreadableStartPageStopsAndFails() async {
        let start = "https://example.com/"
        let netz: [String: Result<WebPage, WebPageError>] = [start: .failure(.hostNotFound)]
        let (bericht, abrufe, ausgaben) = await lies(start, netz: netz)
        XCTAssertEqual(abrufe, [start])
        XCTAssertEqual(ausgaben, [])
        XCTAssertFalse(bericht.ok)
        XCTAssertEqual(bericht.nichtLesbar.count, 1)
    }

    func testFilesThatAreNoPagesAreSkipped() async {
        let start = "https://example.com/gg/"
        let pdf = "https://example.com/gg/doku.pdf"
        let verweise = ["bild.png", "film.mp4", "paket.zip", "style.css", "skript.js", "doku.pdf"].map { "https://example.com/gg/" + $0 }
        let netz: [String: Result<WebPage, WebPageError>] = [start: .success(seite(start, links: verweise)), pdf: .success(seite(pdf))]
        let (_, abrufe, _) = await lies(start, netz: netz)
        XCTAssertEqual(abrufe, [start, pdf])
    }

    func testTheTimeLimitStopsBeforeTheNextPage() async {
        let start = "https://example.com/"
        let links = ["https://example.com/a", "https://example.com/b"]
        let netz: [String: Result<WebPage, WebPageError>] = [start: .success(seite(start, links: links))]
        var aufrufe = 0
        // Die Uhr zeigt beim Start 0 Sekunden, danach 400.
        let (bericht, abrufe, _) = await lies(start, netz: netz, jetzt: {
            aufrufe += 1
            return Date(timeIntervalSince1970: aufrufe <= 2 ? 0 : 400)
        })
        XCTAssertEqual(abrufe, [start])
        XCTAssertEqual(bericht.offen, 2)
        XCTAssertNotNil(bericht.anhalten)
    }

    func testTheLimitOptionIsCheckedAndCapped() {
        XCTAssertEqual(Website.grenze(nil), 10)
        XCTAssertEqual(Website.grenze("1"), 1)
        XCTAssertEqual(Website.grenze("50"), 50)
        XCTAssertEqual(Website.grenze("99"), 50)
        XCTAssertNil(Website.grenze("0"))
        XCTAssertNil(Website.grenze("-2"))
        XCTAssertNil(Website.grenze("abc"))
    }
}
