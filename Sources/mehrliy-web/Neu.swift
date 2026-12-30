import Foundation
import CryptoKit

/// „Was ist neu?“: merkt den Text einer Seite je Adresse. Nur mit `--neu` oder `nur_neu`.
/// Beim nächsten Mal kommen nur die hinzugekommenen und entfernten Absätze. Der Merkstand liegt nur auf diesem Mac.
enum Neu {
    /// Höchstens so viele Stände und so viele Bytes insgesamt; das Älteste fällt zuerst weg.
    static let hoechstensDateien = 200, hoechstensBytes = 50_000_000
    /// Ein einzelner Stand darüber wird nicht gemerkt.
    static let hoechstensJeDatei = 1_000_000
    /// ~/Library/Caches/Mehrliy-Web-Neu
    nonisolated static let ordner = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/Mehrliy-Web-Neu", isDirectory: true)

    struct Stand: Codable {
        let stand: Date
        let absaetze: [String]
    }

    struct Ergebnis {
        let seite: WebPage
        /// Was ausgegeben wird: beim ersten Mal der ganze Text, sonst nur die Änderungen (leer, wenn keine).
        let inhalt: String
        let hinweise: [String]
    }

    /// Der Dateiname ist ein Hash der Adresse, die Adresse selbst steht nicht im Namen.
    static func datei(_ adresse: String, mitLinks: Bool, in ordner: URL) -> URL {
        let schluessel = "\(mitLinks) \(WebAddress.normalized(adresse)?.absoluteString ?? adresse)"
        let hash = SHA256.hash(data: Data(schluessel.utf8)).map { String(format: "%02x", $0) }.joined()
        return ordner.appendingPathComponent(hash + ".json")
    }

    /// Absätze sind durch Leerzeilen getrennt.
    static func absaetze(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Nur Mengen zählen: Umgestellte Absätze sind keine Änderung.
    static func vergleich(alt: [String], neu: [String]) -> (hinzu: [String], weg: [String]) {
        let altMenge = Set(alt), neuMenge = Set(neu)
        return (eindeutig(neu.filter { !altMenge.contains($0) }), eindeutig(alt.filter { !neuMenge.contains($0) }))
    }

    static func eindeutig(_ liste: [String]) -> [String] {
        var gesehen = Set<String>()
        return liste.filter { gesehen.insert($0).inserted }
    }

    static func text(hinzu: [String], weg: [String]) -> String {
        var teile: [String] = []
        if !hinzu.isEmpty { teile.append((["Neu hinzugekommen:"] + hinzu).joined(separator: "\n\n")) }
        if !weg.isEmpty { teile.append((["Entfernt:"] + weg).joined(separator: "\n\n")) }
        return teile.joined(separator: "\n\n")
    }

    /// Liest die Seite und vergleicht sie mit dem Merkstand. Ein Lesefehler wirft, dann bleibt der Stand unverändert.
    /// Eine unfertige Seite wird verglichen, aber nicht gemerkt.
    static func lies(_ adresse: String, mitLinks: Bool, ordner: URL = Neu.ordner, jetzt: Date = Date(),
                     lesen: (String, Bool) async throws -> WebPage = { try await WebPageReader.read($0, withLinks: $1) }) async throws -> Ergebnis {
        let seite = try await lesen(adresse, mitLinks)
        let pfad = datei(adresse, mitLinks: mitLinks, in: ordner)
        let neu = absaetze(seite.text)
        var inhalt: String
        var hinweise: [String]
        if let alt = laden(pfad) {
            let stand = alt.stand.formatted(.iso8601)
            let (hinzu, weg) = vergleich(alt: alt.absaetze, neu: neu)
            if hinzu.isEmpty && weg.isEmpty {
                inhalt = ""
                hinweise = ["Keine Änderung seit dem Stand vom \(stand)."]
            } else {
                inhalt = text(hinzu: hinzu, weg: weg)
                hinweise = ["Änderungen seit dem Stand vom \(stand): \(hinzu.count) neu, \(weg.count) entfernt."]
            }
        } else {
            inhalt = seite.text
            hinweise = ["Zum ersten Mal gemerkt. Beim nächsten Mal kommen nur die Änderungen."]
        }
        if seite.isUnsettled {
            hinweise.append("Stand nicht gemerkt: Die Seite war noch in Bewegung.")
        } else {
            do {
                try sichern(Stand(stand: jetzt, absaetze: neu), nach: pfad, in: ordner)
            } catch {
                hinweise.append("Stand nicht gemerkt: \((error as? WebPageError)?.message ?? error.localizedDescription)")
            }
        }
        return Ergebnis(seite: seite, inhalt: inhalt, hinweise: hinweise)
    }

    static func laden(_ datei: URL) -> Stand? {
        guard let daten = try? Data(contentsOf: datei) else { return nil }
        return try? JSONDecoder().decode(Stand.self, from: daten)
    }

    /// Schreibt nur auf diesem Mac, nur für den Nutzer lesbar (Ordner 0700, Datei 0600).
    static func sichern(_ stand: Stand, nach datei: URL, in ordner: URL,
                        behalten: (dateien: Int, bytes: Int) = (hoechstensDateien, hoechstensBytes)) throws {
        let daten = try JSONEncoder().encode(stand)
        guard daten.count <= hoechstensJeDatei else { throw WebPageError.file("Der Stand ist zu groß und wird nicht gemerkt.") }
        try vorbereiten(ordner)
        try daten.write(to: datei, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: datei.path)
        try aufraeumen(ordner, behalten: behalten)
    }

    static func vorbereiten(_ ordner: URL) throws {
        var st = stat()
        if lstat(ordner.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK { throw WebPageError.file("Der Merkordner ist ein Link und wird nicht benutzt.") }
        } else {
            try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ordner.path)
    }

    /// Entfernt die ältesten Stände, bis Anzahl und Größe passen.
    static func aufraeumen(_ ordner: URL, behalten: (dateien: Int, bytes: Int)) throws {
        var liste = try FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
            .filter { $0.pathExtension == "json" }
            .map { url -> (url: URL, datum: Date, groesse: Int) in
                let werte = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                return (url, werte.contentModificationDate ?? .distantPast, werte.fileSize ?? 0)
            }
        liste.sort { $0.datum > $1.datum }
        var anzahl = 0, bytes = 0
        for eintrag in liste {
            anzahl += 1
            bytes += eintrag.groesse
            if anzahl > behalten.dateien || bytes > behalten.bytes { try? FileManager.default.removeItem(at: eintrag.url) }
        }
    }
}
