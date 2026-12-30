import Foundation
import XCTest
@testable import mehrliy_web

// MARK: - Test-Bausteine nach der Formatbeschreibung (nur für Tests)

private func pu16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
private func pu32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * $0)) & 0xFF) } }
private func pleer(_ n: Int) -> [UInt8] { [UInt8](repeating: 0, count: n) }

/// Ein ZIP ohne Kompression, für odt, ods und odp.
private func odZip(_ eintraege: [(String, [UInt8])]) -> Data {
    var out: [UInt8] = [], zentral: [UInt8] = []
    for (name, d) in eintraege {
        let n = Array(name.utf8), off = out.count
        out += pu32(0x0403_4B50) + pu16(20) + pu16(0) + pu16(0) + pu16(0) + pu16(0) + pu32(0) + pu32(d.count) + pu32(d.count) + pu16(n.count) + pu16(0) + n + d
        zentral += pu32(0x0201_4B50) + pu16(20) + pu16(20) + pu16(0) + pu16(0) + pu16(0) + pu16(0) + pu32(0) + pu32(d.count) + pu32(d.count)
            + pu16(n.count) + pu16(0) + pu16(0) + pu16(0) + pu16(0) + pu32(0) + pu32(off) + n
    }
    let cd = out.count
    out += zentral + pu32(0x0605_4B50) + pu16(0) + pu16(0) + pu16(eintraege.count) + pu16(eintraege.count) + pu32(zentral.count) + pu32(cd) + pu16(0)
    return Data(out)
}

private let odMeta = Array("<?xml version=\"1.0\"?><office:document-meta xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><office:meta><dc:title>Testtitel</dc:title></office:meta></office:document-meta>".utf8)

private func odDatei(_ art: String, _ inhalt: String, manifest: String = "<manifest:manifest/>") -> Data {
    let kopf = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\" xmlns:presentation=\"urn:oasis:names:tc:opendocument:xmlns:presentation:1.0\">"
    return odZip([
        ("mimetype", Array("application/vnd.oasis.opendocument.\(art)".utf8)),
        ("META-INF/manifest.xml", Array(manifest.utf8)),
        ("meta.xml", odMeta),
        ("content.xml", Array((kopf + inhalt + "</office:document-content>").utf8)),
    ])
}

private let odtText = """
<office:body><office:text>
<text:h text:outline-level="1">Überschrift</text:h>
<text:p>Erster <text:span>Absatz</text:span> mit<text:s text:c="3"/>Leer<text:tab/>Tab</text:p>
<text:list><text:list-item><text:p>Punkt eins</text:p><text:list><text:list-item><text:p>Unterpunkt</text:p></text:list-item></text:list></text:list-item><text:list-item><text:p>Punkt zwei</text:p></text:list-item></text:list>
<table:table table:name="T"><table:table-column table:number-columns-repeated="3"/><table:table-row><table:table-cell><text:p>A</text:p></table:table-cell><table:table-cell table:number-columns-repeated="2"><text:p>B</text:p></table:table-cell></table:table-row></table:table>
<text:p>Fußtext<text:note text:note-class="footnote"><text:note-citation>1</text:note-citation><text:note-body><text:p>Die Fußnote.</text:p></text:note-body></text:note></text:p>
</office:text></office:body>
"""

private let odsText = """
<office:body><office:spreadsheet><table:table table:name="Blatt1">
<table:table-row><table:table-cell office:value-type="string"><text:p>Name</text:p></table:table-cell><table:table-cell office:value-type="float" office:value="42"><text:p>42</text:p></table:table-cell></table:table-row>
<table:table-row table:number-rows-repeated="6000"><table:table-cell table:number-columns-repeated="1048576"/></table:table-row>
<table:table-row><table:table-cell office:value-type="date" office:date-value="2026-12-30"><text:p>30.12.2026</text:p></table:table-cell></table:table-row>
</table:table><table:table table:name="Versteckt" table:display="false"><table:table-row><table:table-cell><text:p>geheim</text:p></table:table-cell></table:table-row></table:table>
</office:spreadsheet></office:body>
"""

private let odpText = """
<office:body><office:presentation>
<draw:page draw:name="Folie1"><draw:frame presentation:class="title"><draw:text-box><text:p>Titel Eins</text:p></draw:text-box></draw:frame><draw:frame presentation:class="footer"><draw:text-box><text:p>Fuß</text:p></draw:text-box></draw:frame><draw:frame><draw:text-box><text:list><text:list-item><text:p>Punkt</text:p></text:list-item></text:list></draw:text-box></draw:frame><presentation:notes><draw:frame presentation:class="notes"><draw:text-box><text:p>Notiz hier</text:p></draw:text-box></draw:frame></presentation:notes></draw:page>
<draw:page draw:name="Folie2"><draw:frame><draw:text-box><text:p>Zweite</text:p></draw:text-box></draw:frame></draw:page>
</office:presentation></office:body>
"""

// MARK: - PowerPoint 97 (Bausteine nach [MS-PPT] und [MS-CFB])

/// Ein Satz: Kopf (Version und Instanz, Typ, Länge) und Körper.
private func pRec(_ ver: Int, _ inst: Int = 0, _ typ: Int, _ körper: [UInt8]) -> [UInt8] {
    pu16(ver | (inst << 4)) + pu16(typ) + pu32(körper.count) + körper
}
private func pText(_ s: String) -> [UInt8] { pRec(0, 0, 0x0FA0, s.utf16.flatMap { pu16(Int($0)) }) }
private func pTextBytes(_ bytes: [UInt8]) -> [UInt8] { pRec(0, 0, 0x0FA8, bytes) }
/// Eine Folie: SlideAtom mit notesIdRef (Offset 16), dann Container mit Escher-Textfeld, so wie PowerPoint Freitext ablegt.
private func pFolie(_ texte: [[UInt8]], notiz: Int = 0) -> [UInt8] {
    pRec(0xF, 0, 0x03EE, pRec(0, 2, 0x03EF, pleer(16) + pu32(notiz) + pu32(0))
        + pRec(0xF, 0, 0x040C, pRec(0xF, 0, 0xF002, pRec(0xF, 0, 0xF004, pRec(0xF, 0, 0xF00D, texte.flatMap { $0 })))))
}

/// Ein OLE2-Behälter mit mehreren Strömen. Jeder Strom liegt in regulären Sektoren (mindestens 4096 Bytes).
private func pOle(_ ströme: [(name: String, daten: [UInt8])]) -> Data {
    let ende = 0xFFFF_FFFE, frei = 0xFFFF_FFFF
    var sektoren: [[UInt8]] = [], fat: [Int] = []
    func kette(_ bytes: [UInt8]) -> Int {
        let n = max(1, (bytes.count + 511) / 512), start = sektoren.count
        for k in 0..<n {
            var s = Array(bytes[min(bytes.count, k * 512)..<min(bytes.count, k * 512 + 512)])
            s += pleer(512 - s.count)
            sektoren.append(s)
            fat.append(k + 1 < n ? start + k + 1 : ende)
        }
        return start
    }
    var verz: [UInt8] = []
    func eintrag(_ n: String, typ: Int, start: Int, groesse: Int) -> [UInt8] {
        let namen = Array(n.utf16) + [0]
        var e = namen.flatMap { pu16(Int($0)) } + pleer(64 - namen.count * 2)
        e += pu16(namen.count * 2) + [UInt8(typ), 1] + pu32(frei) + pu32(frei) + pu32(frei) + pleer(36)
        e += pu32(start) + pu32(groesse) + pleer(4)
        return e
    }
    verz = eintrag("Root Entry", typ: 5, start: ende, groesse: 0)
    for s in ströme {
        // Ströme unter 4096 Bytes läsen Leser aus dem Ministrom; hier immer regulär, also auf 4096 auffüllen.
        let daten = s.daten + pleer(max(0, 4096 - s.daten.count))
        verz += eintrag(s.name, typ: 2, start: kette(daten), groesse: daten.count)
    }
    verz += pleer((4 - (ströme.count + 1) % 4) % 4 * 128)
    let verzStart = kette(verz)
    let basis = sektoren.count
    var f = 1
    while basis + f > f * 128 { f += 1 }
    fat += [Int](repeating: 0xFFFF_FFFD, count: f) + [Int](repeating: frei, count: f * 128 - fat.count - f)
    for k in 0..<f { sektoren.append((0..<128).flatMap { pu32(fat[k * 128 + $0]) }) }
    var kopf: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + pleer(16) + pu16(0x3E) + pu16(3) + pu16(0xFFFE) + pu16(9) + pu16(6) + pleer(6)
    kopf += pu32(0) + pu32(f) + pu32(verzStart) + pu32(0) + pu32(4096) + pu32(ende) + pu32(0) + pu32(ende) + pu32(0)
    for k in 0..<109 { kopf += pu32(k < f ? basis + k : frei) }
    return Data(kopf + sektoren.flatMap { $0 })
}

/// Ein Dokument mit Folien. Der erste Text einer Folie steht in der Folienliste, die übrigen im Zeichnungsteil der Folie. `reihenfolge` ist die Folienliste.
/// `geloescht`: eine Folie, die im Verzeichnis steht, aber nicht mehr in der Folienliste.
private func pPräsentation(folien: [(id: Int, texte: [[UInt8]])], reihenfolge: [Int], geloescht: [UInt8]? = nil, notizen: [Int: String] = [:]) -> Data {
    // Notizseiten: Kennung = 256 + Folien-Nummer; Persistenz-Nummern folgen auf Dokument, Folien und die gelöschte Folie.
    let sortiert = folien.sorted(by: { $0.id < $1.id })
    let notizSchluessel = sortiert.map { $0.id }.filter { notizen[$0] != nil }
    let notizBasis = 2 + sortiert.count + (geloescht == nil ? 0 : 1)
    var notizListe: [UInt8] = []
    for (k, id) in notizSchluessel.enumerated() {
        notizListe += pRec(0, 2, 0x03F3, pu32(notizBasis + k) + pu32(0) + pu32(0) + pu32(256 + id) + pu32(0))
    }
    var liste: [UInt8] = []
    for id in reihenfolge {
        liste += pRec(0, 0, 0x03F3, pu32(id) + pleer(16))
        if let f = folien.first(where: { $0.id == id }), let erste = f.texte.first {
            liste += pRec(0, 0, 0x0F9F, pu32(4)) + erste
        }
    }
    var dok: [UInt8] = pRec(0xF, 0, 0x03E8, pRec(0xF, 0, 0x0FF0, liste) + pRec(0xF, 2, 0x0FF0, notizListe))   // Dokument an Stelle 0: Folienliste und Notizliste
    var offsets: [Int] = [0]
    for f in sortiert {
        offsets.append(dok.count)
        dok += pFolie(Array(f.texte.dropFirst()), notiz: notizen[f.id] == nil ? 0 : 256 + f.id)
    }
    if let g = geloescht {
        offsets.append(dok.count)
        dok += pFolie([g])
    }
    for id in notizSchluessel {
        offsets.append(dok.count)
        dok += pRec(0xF, 0, 0x03F0, pRec(0, 0, 0x03F1, pu32(256 + id) + pu32(0)) + pRec(0xF, 0, 0xF00D, pText(notizen[id]!)))
    }
    // Verzeichnis: Nummern ab 1 (Dokument), in der Reihenfolge von `offsets`.
    let persistStart = dok.count
    dok += pRec(0, 0, 0x1772, pu32(1 | (offsets.count << 20)) + offsets.flatMap { pu32($0) })
    let editStart = dok.count
    let edit = pu32(256) + pu16(0) + [0, 3] + pu32(0) + pu32(persistStart) + pu32(1) + pu32(3) + pu16(0) + pu16(0)
    dok += pRec(0, 0, 0x0FF5, edit)
    let benutzer = pRec(0, 0, 0x0FF6, pu32(20) + pu32(0xE391_C05F) + pu32(editStart) + pleer(8))
    return pOle([("PowerPoint Document", dok), ("Current User", benutzer)])
}

private func pFolien(_ data: Data) throws -> String? { try Ppt.markdown(from: data) }

final class OdfPptTests: XCTestCase {
    func testOpenDocumentTextBlocks() throws {
        let md = try Office.markdown(from: odDatei("text", odtText)).text
        XCTAssertTrue(md.contains("# Überschrift"))
        XCTAssertTrue(md.contains("Erster Absatz mit   Leer Tab"), md)
        XCTAssertTrue(md.contains("- Punkt eins\n  - Unterpunkt\n- Punkt zwei"), md)
        XCTAssertTrue(md.contains("| A | B | B |"), md)
        XCTAssertTrue(md.contains("## Fußnoten\n\n1. Die Fußnote."), md)
        XCTAssertFalse(md.contains("Fußtext Die Fußnote"))
    }

    func testOpenDocumentTitleFromMeta() throws {
        XCTAssertEqual(try Office.markdown(from: odDatei("text", odtText)).title, "Testtitel")
    }

    func testOpenDocumentSpreadsheetLimitsAndHiddenSheet() throws {
        let md = try Office.markdown(from: odDatei("spreadsheet", odsText)).text
        XCTAssertTrue(md.contains("## Blatt1"), md)
        XCTAssertTrue(md.contains("| Name | 42 |"), md)
        XCTAssertTrue(md.contains("(gekürzt)"), "Eine Zeile hinter 5000 Zeilen muss als gekürzt gelten: \(md)")
        XCTAssertTrue(md.contains("## Versteckt (ausgeblendet)"), md)
        XCTAssertTrue(md.contains("geheim"), md)
    }

    func testOpenDocumentPresentationSlidesAndNotes() throws {
        let md = try Office.markdown(from: odDatei("presentation", odpText)).text
        XCTAssertTrue(md.contains("## Folie 1\n\nTitel Eins"), md)
        XCTAssertTrue(md.contains("- Punkt"), md)
        XCTAssertTrue(md.contains("Notizen: Notiz hier"), md)
        XCTAssertFalse(md.contains("Fuß"), "Fußzeilen gehören nicht zum Text: \(md)")
        XCTAssertTrue(md.contains("## Folie 2"), md)
        XCTAssertTrue(md.range(of: "Zweite")!.lowerBound > md.range(of: "## Folie 2")!.lowerBound)
    }

    func testOpenDocumentEncryptedIsReported() {
        let daten = odDatei("text", odtText, manifest: "<manifest:file-entry><manifest:encryption-data/></manifest:file-entry>")
        XCTAssertThrowsError(try Office.markdown(from: daten)) { XCTAssertEqual($0 as? OfficeError, .encrypted) }
    }

    func testPowerPointSlidesInPresentationOrder() throws {
        let daten = pPräsentation(folien: [(2, [pText("Erste Folie")]), (3, [pText("Zweite Folie"), pTextBytes([0x47, 0x72, 0xFC, 0xDF, 0x65, 0x0D] + Array("Absatz".utf8))])],
                                  reihenfolge: [3, 2])
        let md = try XCTUnwrap(try pFolien(daten))
        let eins = try XCTUnwrap(md.range(of: "## Folie 1"))
        let zwei = try XCTUnwrap(md.range(of: "## Folie 2"))
        XCTAssertLessThan(eins.lowerBound, zwei.lowerBound)
        XCTAssertTrue(md[eins.lowerBound..<zwei.lowerBound].contains("Zweite Folie"), md)
        XCTAssertTrue(md[zwei.lowerBound...].contains("Erste Folie"), md)
        XCTAssertTrue(md.contains("Grüße\nAbsatz"), md)
    }

    func testPowerPointDeletedSlideIsNotRead() throws {
        let daten = pPräsentation(folien: [(2, [pText("Bleibt")])], reihenfolge: [2], geloescht: pText("NICHT MEHR DA"))
        let md = try XCTUnwrap(try pFolien(daten))
        XCTAssertTrue(md.contains("Bleibt"))
        XCTAssertFalse(md.contains("NICHT MEHR DA"), md)
    }

    func testPowerPointUnknownSlideIsDamaged() {
        let daten = pPräsentation(folien: [(2, [pText("x")])], reihenfolge: [9])
        XCTAssertThrowsError(try pFolien(daten)) { XCTAssertEqual($0 as? OfficeError, .damaged) }
    }

    func testPowerPointEncryptedIsReported() {
        let daten = pOle([("PowerPoint Document", [UInt8](repeating: 0, count: 64)), ("Current User", [UInt8](repeating: 0, count: 24)), ("EncryptedSummary", [1, 2, 3])])
        XCTAssertThrowsError(try pFolien(daten)) { XCTAssertEqual($0 as? OfficeError, .encrypted) }
    }

    func testPowerPointWithoutSlideStreamIsNotPowerPoint() throws {
        XCTAssertNil(try pFolien(pOle([("Workbook", [UInt8](repeating: 0, count: 64))])))
    }
}

extension OdfPptTests {
    /// Notizen: Die Folie 2 hat eine Notizseite (Kennung über notesIdRef), Folie 3 keine. Der Text steht unter Folie 2.
    func testPowerPointNotesAreMatchedByNotesIdentifier() throws {
        let daten = pPräsentation(folien: [(2, [pText("Erste")]), (3, [pText("Zweite")])], reihenfolge: [2, 3], notizen: [2: "Sprechtext"])
        let md = try XCTUnwrap(try pFolien(daten))
        let eins = try XCTUnwrap(md.range(of: "## Folie 1"))
        let zwei = try XCTUnwrap(md.range(of: "## Folie 2"))
        XCTAssertTrue(md[eins.lowerBound..<zwei.lowerBound].contains("Notizen: Sprechtext"), md)
        XCTAssertFalse(md[zwei.lowerBound...].contains("Notizen"), md)
    }
}
