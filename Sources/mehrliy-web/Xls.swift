import Foundation

/// Alte Excel-Dateien (Excel 97 bis 2003): BIFF8 in einem OLE2-Behälter. Gelesen werden Blätter, Texte, Zahlen, Datum, Wahrheitswerte und
/// Formelergebnisse. Ausgabe und Grenzen wie bei xlsx. Läuft nur im abgeschotteten Prozess, wie alle fremden Dateien.
nonisolated enum Xls {
    /// Nil, wenn der Behälter keine Arbeitsmappe enthält (dann ist es z.B. ein altes Word-Dokument).
    static func markdown(from daten: Data) throws -> String? {
        guard let mappe = try Ole(daten).arbeitsmappe() else { return nil }
        var biff = try Biff(mappe)
        return Office.tidy(Office.sheetsMarkdown(try biff.lies()))
    }
}

/// Lies eine Zahl aus Bytes (little endian), nil wenn es nicht passt.
nonisolated private func wert(_ b: [UInt8], _ o: Int, _ n: Int) -> UInt64? {
    guard o >= 0, n > 0, n <= 8, o <= b.count - n else { return nil }
    var v: UInt64 = 0
    for k in 0..<n { v |= UInt64(b[o + k]) << (8 * UInt64(k)) }
    return v
}

// MARK: - OLE2-Behälter

nonisolated struct Ole {
    struct Eintrag { let name: String; let typ: UInt8; let start: UInt32; let groesse: Int }

    private let b: [UInt8]
    private let sektor: Int
    private var fat: [UInt32] = []
    private var minifat: [UInt32] = []
    private var ministrom: [UInt8] = []
    private var verzeichnis: [Eintrag] = []

    private static let ende: UInt32 = 0xFFFF_FFFE, hoechsteEcht: UInt32 = 0xFFFF_FFFA

    init(_ daten: Data) throws {
        let roh = [UInt8](daten)
        guard roh.count >= 512, Array(roh[0..<8]) == [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] else { throw OfficeError.damaged }
        let shift = Int(wert(roh, 0x1E, 2) ?? 0)
        guard shift == 9 || shift == 12, wert(roh, 0x20, 2) == 6 else { throw OfficeError.damaged }
        b = roh
        sektor = 1 << shift
        // Die Sektoren der FAT stehen im Kopf (109 Stück), weitere in der DIFAT-Kette.
        var fatSektoren: [UInt32] = []
        for k in 0..<109 {
            let v = UInt32(wert(roh, 0x4C + 4 * k, 4) ?? 0xFFFF_FFFF)
            if v <= Ole.hoechsteEcht { fatSektoren.append(v) }
        }
        var difat = UInt32(wert(roh, 0x44, 4) ?? 0xFFFF_FFFE)
        var runden = 0
        // Nie mehr Runden als Sektoren in der Datei: Ein DIFAT-Sektor, der auf sich selbst zeigt, wächst sonst endlos.
        let hoechstens = roh.count / sektor
        let difatAnzahl = min(Int(wert(roh, 0x48, 4) ?? 0), hoechstens)
        while difatAnzahl > 0, difat <= Ole.hoechsteEcht, runden < difatAnzahl {
            let d = try Ole.sektorDaten(roh, difat, sektor)
            for k in stride(from: 0, to: sektor - 4, by: 4) {
                let v = UInt32(wert(d, k, 4) ?? 0xFFFF_FFFF)
                if v <= Ole.hoechsteEcht { fatSektoren.append(v) }
            }
            difat = UInt32(wert(d, sektor - 4, 4) ?? 0xFFFF_FFFE)
            runden += 1
        }
        let fatAnzahl = Int(wert(roh, 0x2C, 4) ?? 0)
        guard fatAnzahl > 0, fatAnzahl <= hoechstens, fatAnzahl <= fatSektoren.count else { throw OfficeError.damaged }
        for n in fatSektoren.prefix(fatAnzahl) {
            let d = try Ole.sektorDaten(roh, n, sektor)
            for k in stride(from: 0, to: d.count - 3, by: 4) { fat.append(UInt32(wert(d, k, 4) ?? 0)) }
        }

        let verzeichnisDaten = try Ole.kette(UInt32(wert(roh, 0x30, 4) ?? 0), fat).flatMap { try Ole.sektorDaten(roh, $0, sektor) }
        for k in stride(from: 0, to: verzeichnisDaten.count - 127, by: 128) {
            let laenge = min(Int(wert(verzeichnisDaten, k + 64, 2) ?? 0), 64)
            let zeichen = (0..<max(0, min(laenge, 64) / 2 - 1)).map { UInt16(wert(verzeichnisDaten, k + 2 * $0, 2) ?? 0) }
            verzeichnis.append(Eintrag(name: String(decoding: zeichen, as: UTF16.self), typ: verzeichnisDaten[k + 66],
                                       start: UInt32(wert(verzeichnisDaten, k + 116, 4) ?? 0), groesse: Int(wert(verzeichnisDaten, k + 120, 4) ?? 0)))
        }
        guard let wurzel = verzeichnis.first else { throw OfficeError.damaged }
        ministrom = try strom(wurzel.start, wurzel.groesse, mini: false)
        let miniStart = UInt32(wert(roh, 0x3C, 4) ?? 0xFFFF_FFFE)
        for n in try Ole.kette(miniStart, fat) {
            let d = try Ole.sektorDaten(roh, n, sektor)
            for k in stride(from: 0, to: d.count - 3, by: 4) { minifat.append(UInt32(wert(d, k, 4) ?? 0)) }
        }
    }

    /// Ob der Behälter einen Strom mit diesem Namen hat.
    func hat(_ name: String) -> Bool { verzeichnis.contains { $0.typ == 2 && $0.name == name } }

    /// Der Inhalt eines Stroms mit diesem Namen. Nil, wenn es ihn nicht gibt.
    func datenstrom(_ name: String) throws -> [UInt8]? {
        guard let e = verzeichnis.first(where: { $0.typ == 2 && $0.name == name }) else { return nil }
        return try strom(e.start, e.groesse, mini: e.groesse < 4096)
    }

    /// Der Strom „Workbook“ (Excel 97 und neuer) oder „Book“ (Excel 5). Nil, wenn es keinen gibt.
    func arbeitsmappe() throws -> [UInt8]? {
        guard let e = verzeichnis.first(where: { $0.typ == 2 && ($0.name == "Workbook" || $0.name == "Book") }) else { return nil }
        if e.name == "Book" { throw OfficeError.oldFormat }
        return try strom(e.start, e.groesse, mini: e.groesse < 4096)
    }

    private func strom(_ start: UInt32, _ groesse: Int, mini: Bool) throws -> [UInt8] {
        var out: [UInt8] = []
        if mini {
            for m in try Ole.kette(start, minifat) {
                let o = Int(m) * 64
                guard o < ministrom.count else { throw OfficeError.damaged }
                out += ministrom[o..<min(o + 64, ministrom.count)]
            }
        } else {
            for n in try Ole.kette(start, fat) { out += try Ole.sektorDaten(b, n, sektor) }
        }
        guard out.count >= groesse else { throw OfficeError.damaged }
        return Array(out.prefix(groesse))
    }

    /// Die Sektoren einer Kette. Eine Schleife oder ein ungültiger Verweis ergibt „beschädigt“.
    private static func kette(_ start: UInt32, _ tabelle: [UInt32]) throws -> [UInt32] {
        var liste: [UInt32] = []
        var n = start
        while n != ende {
            guard Int(n) < tabelle.count, liste.count <= tabelle.count else { throw OfficeError.damaged }
            liste.append(n)
            n = tabelle[Int(n)]
        }
        return liste
    }

    private static func sektorDaten(_ b: [UInt8], _ n: UInt32, _ sektor: Int) throws -> [UInt8] {
        let o = (Int(n) + 1) * sektor
        guard n <= hoechsteEcht, o < b.count else { throw OfficeError.damaged }
        return Array(b[o..<min(o + sektor, b.count)])
    }
}

// MARK: - BIFF8

nonisolated private struct Satz {
    let art: Int
    let lage: Int
    let start: Int
    let laenge: Int
    var bereich: Range<Int> { start..<start + laenge }
}

/// Ein Strom aus Sätzen (Record), Texte können über CONTINUE-Sätze weitergehen.
nonisolated private struct Biff {
    private let b: [UInt8]
    private var saetze: [Satz] = []
    private var sst: [String] = []
    private var d1904 = false
    private var formate: [Int: String] = [:]
    private var xfFormate: [Int] = []
    private var xfDatum: [Bool] = []
    private var budget = 20_000_000

    init(_ strom: [UInt8]) throws {
        b = strom
        var pos = 0
        while pos + 4 <= strom.count {
            let laenge = Int(wert(strom, pos + 2, 2) ?? 0)
            guard pos + 4 + laenge <= strom.count else { throw OfficeError.damaged }
            saetze.append(Satz(art: Int(wert(strom, pos, 2) ?? 0), lage: pos, start: pos + 4, laenge: laenge))
            pos += 4 + laenge
        }
    }

    /// Die Blätter in der Reihenfolge der Mappe. Nur Tabellen, keine Diagramme.
    mutating func lies() throws -> [SheetGrid] {
        guard let anfang = saetze.first, anfang.art == 0x0809 else { throw OfficeError.damaged }
        guard wertIn(anfang, 0, 2) == 0x0600 else { throw OfficeError.oldFormat }
        var listen: [(name: String, lage: Int, verborgen: Bool)] = []
        var i = 1
        while i < saetze.count, saetze[i].art != 0x000A, saetze[i].art != 0x0809 {
            let s = saetze[i]
            i += 1
            switch s.art {
            case 0x002F: throw OfficeError.encrypted
            case 0x0022: d1904 = wertIn(s, 0, 2) == 1
            case 0x00FC:
                let (segmente, naechster) = fortsetzung(i - 1)
                sst = try sstLesen(segmente)
                i = naechster
            case 0x0085:
                if let bogen = blattKopf(s) { listen.append(bogen) }
            case 0x041E:
                if let ifmt = wertIn(s, 0, 2), let text = langText(fortsetzung(i - 1).0, ab: 2) { formate[ifmt] = text }
            case 0x00E0: xfFormate.append(wertIn(s, 2, 2) ?? 0)
            default: break
            }
        }
        xfDatum = xfFormate.map { ifmt in (14...22).contains(ifmt) || (45...47).contains(ifmt) || (formate[ifmt].map(Office.isDateCode) ?? false) }
        var blaetter: [SheetGrid] = []
        for bogen in listen {
            guard let j = satzIndex(bei: bogen.lage) else { throw OfficeError.damaged }
            let (grid, cut) = try blatt(ab: j)
            blaetter.append(SheetGrid(name: bogen.name, hidden: bogen.verborgen, grid: grid, cut: cut))
        }
        return blaetter
    }

    private func wertIn(_ s: Satz, _ o: Int, _ n: Int) -> Int? {
        guard o >= 0, o + n <= s.laenge, let v = wert(b, s.start + o, n) else { return nil }
        return Int(v)
    }

    /// Blatt-Kopf im Globalteil: Name, Lage im Strom, sichtbar, Tabelle oder Diagramm.
    private func blattKopf(_ s: Satz) -> (name: String, lage: Int, verborgen: Bool)? {
        guard let lage = wertIn(s, 0, 4), let zustand = wertIn(s, 4, 1), let art = wertIn(s, 5, 1), art == 0 else { return nil }
        var l = Lesen(b, [s.bereich], ab: 6)
        guard let cch = l.roh(1), let fl = l.roh(1), let name = l.zeichen(Int(cch[0]), hoch: fl[0] & 1 != 0) else { return nil }
        return (name, lage, zustand & 3 != 0)
    }

    private func satzIndex(bei lage: Int) -> Int? {
        var lo = 0, hi = saetze.count
        while lo < hi {
            let mitte = (lo + hi) / 2
            if saetze[mitte].lage < lage { lo = mitte + 1 } else { hi = mitte }
        }
        return lo < saetze.count && saetze[lo].lage == lage ? lo : nil
    }

    /// Der Satz an Stelle i und die CONTINUE-Sätze direkt danach.
    private func fortsetzung(_ i: Int) -> ([Range<Int>], Int) {
        var segmente = [saetze[i].bereich]
        var j = i + 1
        while j < saetze.count, saetze[j].art == 0x003C {
            segmente.append(saetze[j].bereich)
            j += 1
        }
        return (segmente, j)
    }

    private func langText(_ segmente: [Range<Int>], ab o: Int) -> String? {
        guard segmente[0].count >= o else { return nil }
        var l = Lesen(b, segmente, ab: o)
        return l.text()
    }

    /// Die Tabelle mit allen gemeinsamen Zeichenketten (SST). Eine Zeichenkette darf über CONTINUE-Sätze gehen.
    private func sstLesen(_ segmente: [Range<Int>]) throws -> [String] {
        guard segmente[0].count >= 8, let anzahl = wert(b, segmente[0].lowerBound + 4, 4) else { throw OfficeError.damaged }
        var l = Lesen(b, segmente, ab: 8)
        var liste: [String] = []
        // Fehlt ein angekündigter Eintrag, ist die Datei beschädigt: sonst fehlen Zellen still.
        while UInt64(liste.count) < anzahl {
            guard let t = l.text() else { throw OfficeError.damaged }
            liste.append(t)
        }
        return liste
    }

    private mutating func blatt(ab start: Int) throws -> ([Int: [Int: String]], Bool) {
        var grid: [Int: [Int: String]] = [:]
        var cut = false
        var ausstehend: (r: Int, c: Int, xf: Int)?
        var i = start
        while i < saetze.count, saetze[i].art != 0x000A, i == start || saetze[i].art != 0x0809 {
            budget -= 1
            guard budget > 0 else { throw OfficeError.damaged }
            let s = saetze[i]
            let vorher = ausstehend
            ausstehend = nil
            var naechster = i + 1
            func setze(_ r: Int?, _ c: Int?, _ xf: Int?, _ text: String?) {
                guard let r, let c, let text, !text.isEmpty else { return }
                if r >= Limits.maxRows || c >= Limits.maxColumns { cut = true; return }
                grid[r, default: [:]][c] = text
            }
            func datum(_ xf: Int?) -> Bool { xf.map { $0 < xfDatum.count && xfDatum[$0] } ?? false }
            switch s.art {
            case 0x00FD:  // LABELSST
                guard let idx = wertIn(s, 6, 4), idx < sst.count else { throw OfficeError.damaged }
                setze(wertIn(s, 0, 2), wertIn(s, 2, 2), nil, sst[idx])
            case 0x0204:  // LABEL
                let (segmente, next) = fortsetzung(i)
                naechster = next
                if s.laenge >= 6 { setze(wertIn(s, 0, 2), wertIn(s, 2, 2), nil, langText(segmente, ab: 6)) }
            case 0x0207:  // STRING, Ergebnis einer Formel
                let (segmente, next) = fortsetzung(i)
                naechster = next
                if let v = vorher { setze(v.r, v.c, nil, langText(segmente, ab: 0)) }
            case 0x0203:  // NUMBER
                if let r = wertIn(s, 0, 2), let c = wertIn(s, 2, 2), let xf = wertIn(s, 4, 2), let bits = wert(b, s.start + 6, 8) {
                    setze(r, c, xf, zahl(Double(bitPattern: bits), datum(xf)))
                }
            case 0x027E:  // RK
                if let r = wertIn(s, 0, 2), let c = wertIn(s, 2, 2), let xf = wertIn(s, 4, 2), let rk = wertIn(s, 6, 4) {
                    setze(r, c, xf, zahl(rkWert(UInt32(rk)), datum(xf)))
                }
            case 0x00BD:  // MULRK: je Zelle Format und RK-Zahl, am Ende die letzte Spalte
                if let r = wertIn(s, 0, 2), let erste = wertIn(s, 2, 2), s.laenge >= 6 {
                    for k in 0..<((s.laenge - 6) / 6) {
                        guard let xf = wertIn(s, 4 + 6 * k, 2), let rk = wertIn(s, 6 + 6 * k, 4) else { break }
                        setze(r, erste + k, xf, zahl(rkWert(UInt32(rk)), datum(xf)))
                    }
                }
            case 0x0205:  // BOOLERR
                if let r = wertIn(s, 0, 2), let c = wertIn(s, 2, 2), let v = wertIn(s, 6, 1), let fehler = wertIn(s, 7, 1) {
                    setze(r, c, nil, fehler == 0 ? (v == 1 ? "WAHR" : "FALSCH") : fehlerText(v))
                }
            case 0x0006:  // FORMULA mit gespeichertem Ergebnis
                if let r = wertIn(s, 0, 2), let c = wertIn(s, 2, 2), let xf = wertIn(s, 4, 2), s.laenge >= 14 {
                    let besonders = b[s.start + 12] == 0xFF && b[s.start + 13] == 0xFF
                    if !besonders, let bits = wert(b, s.start + 6, 8) {
                        setze(r, c, xf, zahl(Double(bitPattern: bits), datum(xf)))
                    } else if besonders {
                        switch b[s.start + 6] {
                        case 0: ausstehend = (r, c, xf)
                        case 1: setze(r, c, nil, b[s.start + 8] == 1 ? "WAHR" : "FALSCH")
                        case 2: setze(r, c, nil, fehlerText(Int(b[s.start + 8])))
                        default: break
                        }
                    }
                }
            default: break
            }
            i = naechster
        }
        return (grid, cut)
    }

    private func zahl(_ d: Double, _ datum: Bool) -> String? {
        guard d.isFinite else { return nil }
        return Office.numberText(String(d), datum, d1904)
    }

    private func rkWert(_ rk: UInt32) -> Double {
        var d = rk & 2 != 0 ? Double(Int32(bitPattern: rk) >> 2) : Double(bitPattern: UInt64(rk & 0xFFFF_FFFC) << 32)
        if rk & 1 != 0 { d /= 100 }
        return d
    }

    private func fehlerText(_ code: Int) -> String {
        [0x00: "#NULL!", 0x07: "#DIV/0!", 0x0F: "#VALUE!", 0x17: "#REF!", 0x1D: "#NAME?", 0x24: "#NUM!", 0x2A: "#N/A"][code] ?? "#FEHLER"
    }
}

/// Ein Lesezeiger über Sätze, die über CONTINUE-Sätze weitergehen.
nonisolated private struct Lesen {
    let b: [UInt8]
    let segmente: [Range<Int>]
    private var s = 0
    private var o: Int

    init(_ b: [UInt8], _ segmente: [Range<Int>], ab start: Int) {
        self.b = b
        self.segmente = segmente
        o = segmente[0].lowerBound + start
    }

    /// Roh n Bytes, über Satzgrenzen hinweg, ohne Kennbytes.
    mutating func roh(_ n: Int) -> [UInt8]? {
        var out: [UInt8] = []
        while out.count < n {
            while s < segmente.count, o >= segmente[s].upperBound { s += 1; if s < segmente.count { o = segmente[s].lowerBound } }
            guard s < segmente.count else { return nil }
            let k = min(n - out.count, segmente[s].upperBound - o)
            out += b[o..<o + k]
            o += k
        }
        return out
    }

    private mutating func ueberspringen(_ n: Int) -> Bool {
        var rest = n
        while rest > 0 {
            while s < segmente.count, o >= segmente[s].upperBound { s += 1; if s < segmente.count { o = segmente[s].lowerBound } }
            guard s < segmente.count else { return false }
            let k = min(rest, segmente[s].upperBound - o)
            o += k
            rest -= k
        }
        return true
    }

    /// Zeichen: bei jedem neuen Satz steht ein Kennbyte davor (hoch = zwei Bytes je Zeichen).
    mutating func zeichen(_ anzahl: Int, hoch: Bool) -> String? {
        var text = ""
        var hb = hoch
        var rest = anzahl
        while rest > 0 {
            if s < segmente.count, o >= segmente[s].upperBound {
                s += 1
                guard s < segmente.count else { return nil }
                o = segmente[s].lowerBound
                if o < segmente[s].upperBound { hb = b[o] & 1 != 0; o += 1 }
                continue
            }
            guard s < segmente.count else { return nil }
            let verfuegbar = segmente[s].upperBound - o
            if hb {
                let k = min(rest, verfuegbar / 2)
                if k == 0 { o = segmente[s].upperBound; continue }  // angefangenes Zeichen am Satzende
                var einheiten: [UInt16] = []
                for n in 0..<k { einheiten.append(UInt16(b[o + 2 * n]) | UInt16(b[o + 2 * n + 1]) << 8) }
                text += String(decoding: einheiten, as: UTF16.self)
                o += 2 * k
                rest -= k
            } else {
                let k = min(rest, verfuegbar)
                for n in 0..<k { text.unicodeScalars.append(Unicode.Scalar(b[o + n])) }
                o += k
                rest -= k
            }
        }
        return text
    }

    /// Ein Text mit Länge (2 Byte), Kennbyte, Zeichen und ggf. Schriftlängen und Erweiterungen.
    /// Reihenfolge nach dem Format: cch, Kennbyte, [cRun], [cbExtRst], Zeichen, dann 4*cRun Bytes Formatläufe, dann cbExtRst Bytes.
    mutating func text() -> String? {
        guard let c = roh(2), let f = roh(1) else { return nil }
        let cch = Int(c[0]) | Int(c[1]) << 8, kennbyte = f[0]
        var laeufe = 0, erweiterung = 0
        if kennbyte & 8 != 0 {
            guard let n = roh(2) else { return nil }
            laeufe = Int(n[0]) | Int(n[1]) << 8
        }
        if kennbyte & 4 != 0 {
            guard let n = roh(4) else { return nil }
            erweiterung = Int(wert(n, 0, 4) ?? 0)
        }
        guard let t = zeichen(cch, hoch: kennbyte & 1 != 0), ueberspringen(4 * laeufe), ueberspringen(erweiterung) else { return nil }
        return t
    }
}
