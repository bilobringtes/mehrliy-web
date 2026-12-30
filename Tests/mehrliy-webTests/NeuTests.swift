import XCTest
@testable import mehrliy_web

/// Ohne Netz: Die Seite ist nachgestellt, der Merkordner ist ein temporärer Ordner.
@MainActor
final class NeuTests: XCTestCase {
    private var ordner: URL!

    override func setUp() {
        ordner = FileManager.default.temporaryDirectory.appendingPathComponent("neu-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: ordner)
    }

    private func seite(_ text: String, unsettled: Bool = false) -> WebPage {
        WebPage(url: URL(string: "https://example.com/")!, title: "Titel", text: text, isUnsettled: unsettled)
    }

    private func lies(_ text: String, unsettled: Bool = false, jetzt: Date = Date()) async throws -> Neu.Ergebnis {
        try await Neu.lies("https://example.com/", mitLinks: false, ordner: ordner, jetzt: jetzt, lesen: { _, _ in self.seite(text, unsettled: unsettled) })
    }

    private func gemerkteDatei() throws -> URL {
        let dateien = try FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil)
        return try XCTUnwrap(dateien.first)
    }

    func testTheFirstReadShowsEverythingAndStoresIt() async throws {
        let ergebnis = try await lies("Erster Absatz.\n\nZweiter Absatz.")
        XCTAssertEqual(ergebnis.inhalt, "Erster Absatz.\n\nZweiter Absatz.")
        XCTAssertTrue(ergebnis.hinweise.contains { $0.contains("Zum ersten Mal gemerkt") })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: ordner.path).count, 1)
    }

    func testAnUnchangedPageSaysSo() async throws {
        _ = try await lies("A\n\nB")
        let ergebnis = try await lies("A\n\nB")
        XCTAssertEqual(ergebnis.inhalt, "")
        XCTAssertTrue(ergebnis.hinweise.contains { $0.hasPrefix("Keine Änderung seit dem Stand vom") })
    }

    func testOnlyAddedAndRemovedParagraphsAreShownSeparately() async throws {
        _ = try await lies("A\n\nB\n\nC")
        let ergebnis = try await lies("A\n\nC\n\nD")
        XCTAssertEqual(ergebnis.inhalt, "Neu hinzugekommen:\n\nD\n\nEntfernt:\n\nB")
        XCTAssertTrue(ergebnis.hinweise.contains { $0.contains("1 neu, 1 entfernt") })
    }

    func testReorderedParagraphsAreNoChange() async throws {
        _ = try await lies("A\n\nB")
        let ergebnis = try await lies("B\n\nA")
        XCTAssertEqual(ergebnis.inhalt, "")
    }

    func testAFailedReadKeepsTheOldState() async throws {
        _ = try await lies("A\n\nB")
        let vorher = try Data(contentsOf: gemerkteDatei())
        do {
            _ = try await Neu.lies("https://example.com/", mitLinks: false, ordner: ordner, lesen: { _, _ in throw WebPageError.hostNotFound })
            XCTFail("Der Lesefehler muss durchkommen.")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: gemerkteDatei()), vorher)
        let ergebnis = try await lies("A\n\nB")
        XCTAssertEqual(ergebnis.inhalt, "", "Der alte Stand ist noch da.")
    }

    func testAnUnsettledPageIsCompareButNotStored() async throws {
        let ergebnis = try await lies("A", unsettled: true)
        XCTAssertTrue(ergebnis.hinweise.contains { $0.hasPrefix("Stand nicht gemerkt") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: ordner.path))
    }

    func testFolderAndFileAreOnlyForTheUser() async throws {
        _ = try await lies("A")
        let ordnerRechte = try FileManager.default.attributesOfItem(atPath: ordner.path)[.posixPermissions] as? Int
        let dateiRechte = try FileManager.default.attributesOfItem(atPath: try gemerkteDatei().path)[.posixPermissions] as? Int
        XCTAssertEqual(ordnerRechte, 0o700)
        XCTAssertEqual(dateiRechte, 0o600)
    }

    func testTheFileNameIsAHashNotTheAddress() {
        let name = Neu.datei("https://example.com/geheim/seite", mitLinks: false, in: ordner).lastPathComponent
        XCTAssertEqual(name.count, 64 + ".json".count)
        XCTAssertFalse(name.contains("example"))
        XCTAssertNotEqual(name, Neu.datei("https://example.com/geheim/seite", mitLinks: true, in: ordner).lastPathComponent)
    }

    func testTheOldestStatesGoFirst() throws {
        try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        let heute = Date()
        for i in 0..<3 {
            let url = ordner.appendingPathComponent("\(i).json")
            try Data("{}".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: heute.addingTimeInterval(Double(i) * 60)], ofItemAtPath: url.path)
        }
        try Neu.aufraeumen(ordner, behalten: (2, 50_000_000))
        let uebrig = try FileManager.default.contentsOfDirectory(atPath: ordner.path).sorted()
        XCTAssertEqual(uebrig, ["1.json", "2.json"])
    }

    func testTheByteLimitAlsoRemovesOldStates() throws {
        try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        let heute = Date()
        for i in 0..<2 {
            let url = ordner.appendingPathComponent("\(i).json")
            try Data(repeating: 65, count: 100).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: heute.addingTimeInterval(Double(i) * 60)], ofItemAtPath: url.path)
        }
        try Neu.aufraeumen(ordner, behalten: (10, 150))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: ordner.path), ["1.json"])
    }
}
