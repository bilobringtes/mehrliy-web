import Foundation

/// Alte PowerPoint-Dateien (PowerPoint 97 bis 2003): Folien mit ihrem Text, in der Reihenfolge der Präsentation. Aufbau nach [MS-PPT].
/// Notizen stehen wie bei pptx unter der Folie. Kopf- und Fußzeilen der Folien (Angaben im Dokument) fehlen (shortcut: nur Text auf der Folie, bis die Angaben je Folie gelesen werden). Läuft nur im abgeschotteten Prozess.
nonisolated enum Ppt {
    /// Nil, wenn der Behälter keinen Strom „PowerPoint Document“ hat (dann ist es keine Präsentation).
    static func markdown(from daten: Data) throws -> String? {
        let ole = try Ole(daten)
        guard let dok = try ole.datenstrom("PowerPoint Document") else { return nil }
        if ole.hat("EncryptedSummary") { throw OfficeError.encrypted }
        guard let benutzer = try ole.datenstrom("Current User") else { throw OfficeError.damaged }

        // Die neueste Fassung: Current User zeigt auf das letzte UserEditAtom, dieses auf das Verzeichnis und das Dokument.
        guard let edit = le32(benutzer, 16), edit >= 0 else { throw OfficeError.damaged }
        let aktuell = try satz(dok, edit, dok.count)
        guard aktuell.typ == 0x0FF5, let docRef = le32(dok, aktuell.body.lowerBound + 16) else { throw OfficeError.damaged }
        let karte = try persistKarte(dok, edit: edit)
        guard let docOffset = karte[docRef] else { throw OfficeError.damaged }
        let dokument = try satz(dok, docOffset, dok.count)
        guard dokument.typ == 0x03E8 else { throw OfficeError.damaged }

        // Folienliste (SlideListWithText, Instanz 0) in Präsentationsreihenfolge. Text direkt dahinter gehört zur Folie davor.
        var folien: [(id: Int, texte: [String])] = []
        // Notizseiten: Kennung (notesIdRef der Folie) -> persistIdRef des NotesContainers
        var notizIds: [(persist: Int, kennung: Int)] = []
        var gefunden = false
        var o = dokument.body.lowerBound
        while o < dokument.body.upperBound {
            let r = try satz(dok, o, dokument.body.upperBound)
            if r.typ == 0x0FF0, r.instanz == 0 || r.instanz == 2 {
                gefunden = gefunden || r.instanz == 0
                var p = r.body.lowerBound
                while p < r.body.upperBound {
                    let k = try satz(dok, p, r.body.upperBound)
                    if k.typ == 0x03F3, r.instanz == 2 {
                        guard let id = le32(dok, k.body.lowerBound), let kennung = le32(dok, k.body.lowerBound + 12) else { throw OfficeError.damaged }
                        notizIds.append((id, kennung))
                    } else if k.typ == 0x03F3 {
                        guard let id = le32(dok, k.body.lowerBound) else { throw OfficeError.damaged }
                        folien.append((id, []))
                    } else if k.typ == 0x0FA0 || k.typ == 0x0FA8 {
                        guard !folien.isEmpty else { throw OfficeError.damaged }
                        folien[folien.count - 1].texte.append(zeichen(dok, k))
                    }
                    p = k.next
                }
            }
            o = r.next
        }
        // Ohne Folienliste hat die Präsentation keine Folien (so schreibt PowerPoint eine leere Datei).
        guard gefunden else { return "Die Präsentation hat keine Folien." }

        // Notizseiten: notesIdRef der Folie (SlideAtom) ist die Kennung aus der Notizliste (Instanz 2), die auf den Notizcontainer zeigt.
        var notizen: [Int: Satz] = [:]
        for n in notizIds {
            guard let off = karte[n.persist] else { throw OfficeError.damaged }
            let rec = try satz(dok, off, dok.count)
            guard rec.typ == 0x03F0 else { throw OfficeError.damaged }
            notizen[n.kennung] = rec
        }

        var md = MdBuilder()
        for (n, folie) in folien.enumerated() {
            guard let off = karte[folie.id] else { throw OfficeError.damaged }
            let rec = try satz(dok, off, dok.count)
            guard rec.typ == 0x03EE else { throw OfficeError.damaged }
            var texte = folie.texte
            try alleText(dok, rec.body, 0, &texte)
            var sec = MdBuilder()
            sec.add("## Folie \(n + 1)")
            for t in texte {
                for zeile in t.components(separatedBy: "\r") where istText(zeile) {
                    sec.add(zeile.trimmingCharacters(in: .whitespaces), tight: true)
                }
            }
            // Notizen: die Folie zeigt mit notesIdRef (SlideAtom, Offset 16) auf ihre Notizseite.
            if let notiz = try notizText(dok, rec, notizen), !notiz.isEmpty {
                sec.add("Notizen: " + notiz)
            }
            // Ohne Text: sagen, statt eine leere Folie still auszugeben (Tabellen und manche Vorlagen werden nicht gelesen).
            if texte.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { sec.add("Kein Text erkannt.") }
            md.add(sec.out)
        }
        return Office.tidy(md.out)
    }

    /// Felder wie die Foliennummer stehen als „*“ im Text und gehören nicht zum Inhalt. Leere Zeilen auch nicht.
    private static func istText(_ zeile: String) -> Bool {
        let s = zeile.trimmingCharacters(in: .whitespaces)
        return !s.isEmpty && s != "*"
    }

    /// Text der Notizseite einer Folie, Absätze mit Leerzeichen verbunden. Nil ohne Notizseite.
    private static func notizText(_ dok: [UInt8], _ folie: Satz, _ notizen: [Int: Satz]) throws -> String? {
        var o = folie.body.lowerBound
        while o < folie.body.upperBound {
            let r = try satz(dok, o, folie.body.upperBound)
            if r.typ == 0x03EF {
                guard let ref = le32(dok, r.body.lowerBound + 16), ref != 0 else { return nil }
                // Ohne gefundene Notizseite steht das in der Ausgabe, statt die ganze Datei abzulehnen.
                guard let seite = notizen[ref] else { return "nicht lesbar" }
                var texte: [String] = []
                try alleText(dok, seite.body, 0, &texte)
                return texte.joined(separator: "\r").components(separatedBy: "\r").map { $0.trimmingCharacters(in: .whitespaces) }.filter(istText).joined(separator: " ")
            }
            o = r.next
        }
        return nil
    }

    /// Verzeichnis der Teile: Nummer -> Stelle im Strom. Die neueste Fassung gewinnt, ältere Fassungen füllen nur Lücken.
    private static func persistKarte(_ dok: [UInt8], edit: Int) throws -> [Int: Int] {
        var karte: [Int: Int] = [:]
        var aktuell: Int? = edit
        var schritte = 0
        while let o = aktuell {
            schritte += 1
            guard schritte < 1000 else { throw OfficeError.damaged }
            let e = try satz(dok, o, dok.count)
            guard e.typ == 0x0FF5, let vorher = le32(dok, e.body.lowerBound + 8), let verz = le32(dok, e.body.lowerBound + 12) else { throw OfficeError.damaged }
            let d = try satz(dok, verz, dok.count)
            guard d.typ == 0x1772 else { throw OfficeError.damaged }
            var q = d.body.lowerBound
            while q < d.body.upperBound {
                guard let kopf = le32(dok, q) else { throw OfficeError.damaged }
                let anzahl = kopf >> 20, basis = kopf & 0xFFFFF
                q += 4
                for i in 0..<anzahl {
                    guard let off = le32(dok, q) else { throw OfficeError.damaged }
                    if karte[basis + i] == nil { karte[basis + i] = off }
                    q += 4
                }
            }
            if vorher == 0 { break }
            guard vorher < o else { throw OfficeError.damaged }
            aktuell = vorher
        }
        return karte
    }

    /// Ein Satz: Kopf mit Version, Typ und Länge (8 Bytes). Passt die Länge nicht, ist die Datei beschädigt.
    private struct Satz {
        let ver: Int, typ: Int, instanz: Int, body: Range<Int>, next: Int
    }

    private static func satz(_ b: [UInt8], _ o: Int, _ ende: Int) throws -> Satz {
        guard let kopf = le16(b, o), let typ = le16(b, o + 2), let laenge = le32(b, o + 4), o + 8 + laenge <= ende else { throw OfficeError.damaged }
        return Satz(ver: kopf & 0xF, typ: typ, instanz: kopf >> 4, body: (o + 8)..<(o + 8 + laenge), next: o + 8 + laenge)
    }

    /// Alle Textsätze unterhalb eines Containers, auch in Escher-Zeichnungen (Container haben Version 0xF).
    private static func alleText(_ dok: [UInt8], _ bereich: Range<Int>, _ tiefe: Int, _ out: inout [String]) throws {
        guard tiefe < 64 else { throw OfficeError.damaged }
        var o = bereich.lowerBound
        while o < bereich.upperBound {
            let r = try satz(dok, o, bereich.upperBound)
            if r.ver == 0xF {
                try alleText(dok, r.body, tiefe + 1, &out)
            } else if r.typ == 0x0FA0 || r.typ == 0x0FA8 {
                out.append(zeichen(dok, r))
            }
            o = r.next
        }
    }

    /// Text eines Satzes: UTF-16 (0x0FA0) oder Windows-1252 (0x0FA8). Absätze bleiben als \r, Zeilenumbrüche werden Leerzeichen.
    private static func zeichen(_ b: [UInt8], _ r: Satz) -> String {
        let daten = Array(b[r.body])
        let s: String
        if r.typ == 0x0FA0 {
            let einheiten = stride(from: 0, to: daten.count - 1, by: 2).map { UInt16(daten[$0]) | UInt16(daten[$0 + 1]) << 8 }
            s = String(decoding: einheiten, as: UTF16.self)
        } else {
            s = String(bytes: daten, encoding: .windowsCP1252) ?? ""
        }
        var out = ""
        for u in s.unicodeScalars {
            if u == "\u{0B}" { out.append(" ") } else if u == "\r" || u == "\t" || u.value >= 0x20 { out.unicodeScalars.append(u) }
        }
        return out
    }

    private static func le16(_ b: [UInt8], _ o: Int) -> Int? {
        guard o >= 0, o <= b.count - 2 else { return nil }
        return Int(b[o]) | Int(b[o + 1]) << 8
    }

    private static func le32(_ b: [UInt8], _ o: Int) -> Int? {
        guard o >= 0, o <= b.count - 4 else { return nil }
        return Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16 | Int(b[o + 3]) << 24
    }
}
