import Foundation
import XCTest
@testable import mehrliy_web

// MARK: - Test-Bausteine: alte Excel-Datei (nur für Tests)

private func satz(_ art: Int, _ körper: [UInt8]) -> [UInt8] {
    [UInt8(art & 0xFF), UInt8(art >> 8), UInt8(körper.count & 0xFF), UInt8(körper.count >> 8)] + körper
}
private func u16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
private func u32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * $0)) & 0xFF) } }
private func f64(_ d: Double) -> [UInt8] { (0..<8).map { UInt8((d.bitPattern >> (8 * UInt64($0))) & 0xFF) } }
private func leer(_ n: Int) -> [UInt8] { [UInt8](repeating: 0, count: n) }
/// Kurzer Text mit einem Byte je Zeichen (Latin-1).
private func kurz(_ text: String) -> [UInt8] { u16(text.count) + [0] + Array(text.utf8) }
/// Zeichen je zwei Bytes (UTF-16 LE), mit Kennbyte 1.
private func unicodeZeichen(_ text: String) -> [UInt8] { text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } }
private func zelle(_ art: Int, _ r: Int, _ c: Int, _ xf: Int, _ rest: [UInt8]) -> [UInt8] { satz(art, u16(r) + u16(c) + u16(xf) + rest) }
private func blattBeginn() -> [UInt8] { satz(0x0809, [0, 6, 0x10, 0] + leer(12)) }
private func blattEnde() -> [UInt8] { satz(0x000A, []) }

/// Die Arbeitsmappe: Globalteil mit Blattverzeichnis, dann die Blätter. Die Lagen der Blätter stehen im Verzeichnis.
private func mappe(vorne: [UInt8] = [], blaetter: [(name: String, verborgen: Bool, inhalt: [UInt8])]) -> [UInt8] {
    func globalTeil(_ lagen: [Int]) -> [UInt8] {
        var g = satz(0x0809, [0, 6, 5, 0] + leer(12)) + vorne
        for (k, bl) in blaetter.enumerated() {
            g += satz(0x0085, u32(lagen[k]) + [bl.verborgen ? 1 : 0, 0] + [UInt8(bl.name.count), 0] + Array(bl.name.utf8))
        }
        return g + blattEnde()
    }
    let blatt = blaetter.map { blattBeginn() + $0.inhalt + blattEnde() }
    var lagen: [Int] = [], pos = globalTeil(blaetter.map { _ in 0 }).count
    for b in blatt { lagen.append(pos); pos += b.count }
    return globalTeil(lagen) + blatt.flatMap { $0 }
}

/// Ein OLE2-Behälter mit einem Strom. Ab 4096 Bytes regulär, darunter im Ministrom. `schleife`: der erste FAT-Eintrag zeigt auf sich selbst.
private func ole(_ strom: [UInt8], name: String = "Workbook", schleife: Bool = false) -> Data {
    let ende: UInt32 = 0xFFFF_FFFE, frei: UInt32 = 0xFFFF_FFFF
    var sektoren: [[UInt8]] = [], fat: [UInt32] = []
    func kette(_ bytes: [UInt8]) -> UInt32 {
        let n = max(1, (bytes.count + 511) / 512), start = sektoren.count
        for k in 0..<n {
            var s = Array(bytes[min(bytes.count, k * 512)..<min(bytes.count, k * 512 + 512)])
            s += leer(512 - s.count)
            sektoren.append(s)
            fat.append(k + 1 < n ? UInt32(start + k + 1) : ende)
        }
        return UInt32(start)
    }
    let mini = strom.count < 4096
    var ministrom: [UInt8] = [], minifat: [UInt32] = []
    var streamStart: UInt32 = 0
    if mini {
        ministrom = strom + leer((64 - strom.count % 64) % 64)
        let n = ministrom.count / 64
        minifat = (0..<n).map { $0 + 1 < n ? UInt32($0 + 1) : ende }
        streamStart = kette(ministrom)
    } else {
        streamStart = kette(strom)
    }
    let verzeichnis = kette(verzeichnisBytes(rootStart: mini ? streamStart : ende, rootGroesse: ministrom.count,
                                             name: name, start: mini ? 0 : streamStart, groesse: strom.count))
    let miniStart: UInt32 = mini ? kette(minifat.flatMap { u32(Int($0)) } + leer((512 - minifat.count * 4 % 512) % 512)) : ende
    let basis = sektoren.count
    var f = 1
    while basis + f > f * 128 { f += 1 }
    fat += [UInt32](repeating: 0xFFFF_FFFD, count: f) + [UInt32](repeating: frei, count: f * 128 - fat.count - f)
    if schleife { fat[0] = 0 }
    for k in 0..<f {
        sektoren.append((0..<128).flatMap { u32(Int(fat[k * 128 + $0])) })
    }
    var kopf = [UInt8](arrayLiteral: 0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1) + leer(16) + u16(0x3E) + u16(3) + u16(0xFFFE) + u16(9) + u16(6) + leer(6)
    kopf += u32(0) + u32(f) + u32(Int(verzeichnis)) + u32(0) + u32(4096) + u32(Int(miniStart)) + u32(mini ? (minifat.count * 4 + 511) / 512 : 0)
    kopf += u32(Int(ende)) + u32(0)
    for k in 0..<109 { kopf += u32(k < f ? basis + k : Int(frei)) }
    kopf += leer(512 - kopf.count)
    return Data(kopf + sektoren.flatMap { $0 })
}

/// Ein Verzeichnis mit Wurzel (Index 0) und Strom (Index 1).
private func verzeichnisBytes(rootStart: UInt32, rootGroesse: Int, name: String, start: UInt32, groesse: Int) -> [UInt8] {
    func eintrag(_ n: String, typ: UInt8, start: UInt32, groesse: Int, child: UInt32) -> [UInt8] {
        let namen = Array(n.utf16) + [0]
        var e = namen.flatMap { u16(Int($0)) } + leer(64 - namen.count * 2)
        e += u16(namen.count * 2) + [typ, 1] + u32(0xFFFF_FFFF) + u32(0xFFFF_FFFF) + u32(Int(child))
        e += leer(36) + u32(Int(start)) + u32(groesse) + leer(4)
        return e
    }
    var v = eintrag("Root Entry", typ: 5, start: rootStart, groesse: rootGroesse, child: 1)
    v += eintrag(name, typ: 2, start: start, groesse: groesse, child: 0xFFFF_FFFF)
    v += eintrag("", typ: 0, start: 0, groesse: 0, child: 0xFFFF_FFFF) + eintrag("", typ: 0, start: 0, groesse: 0, child: 0xFFFF_FFFF)
    return v
}

/// Standardmappe mit zwei Blättern, Zahlen, Datum, Formel, Wahrheitswert, SST über CONTINUE mit Umlauten und einem ausgeblendeten Blatt.
private func beispielStrom() -> [UInt8] {
    // SST: "Name", "Umlaut Äöü" (über CONTINUE geteilt), "Ergebnis", "geheim"
    let sst1 = u32(4) + u32(4) + kurz("Name") + [10, 0, 1] + unicodeZeichen("Umla")
    let sst2 = [1] + unicodeZeichen("ut Äöü") + kurz("Ergebnis") + kurz("geheim")
    let xf0 = satz(0x00E0, [0, 0, 0, 0] + leer(16))
    let xf1 = satz(0x00E0, [0, 0, 14, 0] + leer(16))
    let vorne = xf0 + xf1 + satz(0x00FC, sst1) + satz(0x003C, sst2)
    let blatt1 = zelle(0x00FD, 0, 0, 0, u32(0)) + zelle(0x00FD, 0, 1, 0, u32(1))
        + zelle(0x0203, 1, 0, 0, f64(42.5)) + zelle(0x027E, 1, 1, 0, u32((7 << 2) | 2))
        + satz(0x00BD, u16(2) + u16(0) + u16(0) + u32((3 << 2) | 2) + u16(0) + u32((4 << 2) | 2) + u16(1))
        + zelle(0x0203, 3, 0, 1, f64(45000))
        + zelle(0x0006, 4, 0, 0, f64(2) ) + zelle(0x0006, 4, 1, 0, [0, 0, 0, 0, 0, 0, 0xFF, 0xFF]) + satz(0x0207, kurz("Ergebnis"))
        + zelle(0x0205, 5, 0, 0, [1, 0]) + satz(0x0204, u16(5) + u16(1) + u16(0) + kurz("Langtext"))
    let blatt2 = zelle(0x00FD, 0, 0, 0, u32(3))
    return mappe(vorne: vorne, blaetter: [("Daten", false, blatt1), ("Zwei", true, blatt2)])
}

final class XlsTests: XCTestCase {
    private func lies(_ d: Data) throws -> String? { try Xls.markdown(from: d) }

    func testBeispielWirdGelesenWieXlsx() throws {
        let text = try XCTUnwrap(try lies(ole(beispielStrom())))
        XCTAssertEqual(text, """
        ## Daten

        | Name | Umlaut Äöü |
        | --- | --- |
        | 42.5 | 7 |
        | 3 | 4 |
        | 2023-03-15 |  |
        | 2 | Ergebnis |
        | WAHR | Langtext |

        ## Zwei (ausgeblendet)

        | geheim |
        | --- |
        """)
    }

    func testGrosserBehaelterMitRegulaeremStrom() throws {
        // Über 4096 Bytes: der Strom liegt in regulären Sektoren, nicht im Ministrom.
        let gross = mappe(blaetter: [("Gross", false, zelle(0x0203, 0, 0, 0, f64(1.5)) + zelle(0x0203, 1, 0, 0, f64(-2)))])
        let text = try XCTUnwrap(try lies(ole(gross + satz(0x0FFF, leer(4500)))))
        XCTAssertEqual(text, "## Gross\n\n| 1.5 |\n| --- |\n| -2 |")
    }

    func testDatumMit1904() throws {
        let m = mappe(vorne: satz(0x0022, [1, 0]) + satz(0x00E0, [0, 0, 14, 0] + leer(16)), blaetter: [("A", false, zelle(0x0203, 0, 0, 0, f64(0)))])
        XCTAssertEqual(try lies(ole(m)), "## A\n\n| 1904-01-01 |\n| --- |")
    }

    func testZeilenGrenzeMitGekuerzt() throws {
        let m = mappe(blaetter: [("A", false, zelle(0x0203, 5000, 0, 0, f64(1)))])
        XCTAssertTrue(try XCTUnwrap(try lies(ole(m))).contains("(gekürzt)"))
    }

    func testVerschluesselungWirdGemeldet() {
        let m = mappe(vorne: satz(0x002F, leer(4)), blaetter: [("A", false, [])])
        XCTAssertThrowsError(try lies(ole(m))) { XCTAssertEqual($0 as? OfficeError, .encrypted) }
    }

    func testAlteBiffFassungWirdNichtGelesen() {
        var m = mappe(blaetter: [("A", false, [])])
        m[4] = 0x00; m[5] = 0x05  // BOF-Version 0x0500
        XCTAssertThrowsError(try lies(ole(m))) { XCTAssertEqual($0 as? OfficeError, .oldFormat) }
        XCTAssertThrowsError(try lies(ole(m, name: "Book"))) { XCTAssertEqual($0 as? OfficeError, .oldFormat) }
    }

    func testWordDokumentLaeuftWieBisher() throws {
        XCTAssertNil(try lies(ole([1, 2, 3, 4, 5], name: "WordDocument")))
    }

    func testFatSchleifeIstBeschaedigt() {
        XCTAssertThrowsError(try lies(ole(beispielStrom() + leer(5000), schleife: true)))
    }

    func testAbgeschnittenNieAbsturz() {
        let voll = ole(beispielStrom())
        for n in stride(from: 0, to: voll.count, by: 7) { _ = try? lies(voll.prefix(n)) }
    }

    func testZufaelligeAenderungenNieAbsturz() {
        var voll = [UInt8](ole(beispielStrom()))
        var saat: UInt64 = 12345
        for _ in 0..<2000 {
            saat = saat &* 6364136223846793005 &+ 1442695040888963407
            let stelle = Int(saat >> 33) % voll.count
            voll[stelle] = UInt8(truncatingIfNeeded: saat >> 17)
            _ = try? lies(Data(voll))
        }
    }

    /// Formatierter Text nach dem Format: cch, Kennbyte, cRun, cbExtRst, Zeichen, Formatläufe, Erweiterung.
    private func formatiert(_ latin: String, laeufe: Int, ext: [UInt8]) -> [UInt8] {
        u16(latin.count) + [0x08 | 0x04] + u16(laeufe) + u32(ext.count) + Array(latin.utf8) + leer(4 * laeufe) + ext
    }

    func testFormatierteUndErweiterteTexte() throws {
        // SST: "Fett" (formatiert, mit Erweiterung), "Umlaut Äöü" (formatiert, Unicode, Zeichen über CONTINUE geteilt, Läufe danach)
        let sst1 = u32(2) + u32(2) + formatiert("Fett", laeufe: 2, ext: [9, 9, 9])
            + u16(10) + [0x01 | 0x08 | 0x04] + u16(1) + u32(2) + unicodeZeichen("Umla")
        let sst2 = [1] + unicodeZeichen("ut Äöü") + leer(4) + [7, 7]
        let xf0 = satz(0x00E0, [0, 0, 0, 0] + leer(16))
        let vorne = xf0 + satz(0x00FC, sst1) + satz(0x003C, sst2)
        let blatt = zelle(0x00FD, 0, 0, 0, u32(0)) + zelle(0x00FD, 0, 1, 0, u32(1))
            + satz(0x0204, u16(1) + u16(0) + u16(0) + formatiert("Label", laeufe: 1, ext: [1, 2]))
        let text = try XCTUnwrap(try lies(ole(mappe(vorne: vorne, blaetter: [("Fmt", false, blatt)]))))
        XCTAssertEqual(text, "## Fmt\n\n| Fett | Umlaut Äöü |\n| --- | --- |\n| Label |  |")
    }

    func testFehlendeSstEintraegeSindBeschaedigt() {
        // Angekündigt: 3 Einträge, enthalten: 2
        let sst = u32(3) + u32(3) + kurz("eins") + kurz("zwei")
        let vorne = satz(0x00E0, [0, 0, 0, 0] + leer(16)) + satz(0x00FC, sst)
        XCTAssertThrowsError(try lies(ole(mappe(vorne: vorne, blaetter: [("A", false, [])])))) { XCTAssertEqual($0 as? OfficeError, .damaged) }
    }

    func testLabelsstAufFehlendenEintragIstBeschaedigt() {
        let sst = u32(1) + u32(1) + kurz("eins")
        let vorne = satz(0x00E0, [0, 0, 0, 0] + leer(16)) + satz(0x00FC, sst)
        let blatt = zelle(0x00FD, 0, 0, 0, u32(5))
        XCTAssertThrowsError(try lies(ole(mappe(vorne: vorne, blaetter: [("A", false, blatt)])))) { XCTAssertEqual($0 as? OfficeError, .damaged) }
    }

    /// DIFAT-Sektor zeigt auf sich selbst, die Anzahl der DIFAT-Sektoren ist riesig: muss schnell „beschädigt“ ergeben.
    func testDifatSchleifeMitRiesigerAnzahlIstBeschaedigt() {
        let frei: UInt32 = 0xFFFF_FFFF
        var kopf = [UInt8](arrayLiteral: 0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1) + leer(16) + u16(0x3E) + u16(3) + u16(0xFFFE) + u16(9) + u16(6) + leer(6)
        kopf += u32(0) + u32(0xFFFF_FFFF) + u32(0) + u32(0) + u32(4096) + u32(0xFFFF_FFFE) + u32(0) + u32(0) + u32(0xFFFF_FFFF)
        for _ in 0..<109 { kopf += u32(Int(frei)) }
        // Sektor 0 besteht nur aus Nullen: jeder Eintrag verweist auf Sektor 0, also auch der Folgeverweis am Ende.
        let datei = Data(kopf + leer(512))
        let start = Date()
        XCTAssertThrowsError(try lies(datei)) { XCTAssertEqual($0 as? OfficeError, .damaged) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testGrosseLaengenangabenNieAbsturz() {
        var m = beispielStrom()
        m[2] = 0xFF; m[3] = 0xFF  // Satzlänge des ersten Satzes
        XCTAssertNoThrow(try? lies(ole(m)))
    }
}
