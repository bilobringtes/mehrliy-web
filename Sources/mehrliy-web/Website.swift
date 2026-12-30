import Foundation

/// Liest eine ganze Website: die Startseite und die Seiten, die sie verlinkt, im selben Rechner und Ordner. Seite für Seite, nie mehr als die Grenze an Abrufen.
/// Jede Seite läuft über `WebPageReader.read`, also gelten Heimnetz-Schutz, Adressprüfung und robots.txt wie überall.
enum Website {
    static let standard = 10, hoechstens = 50
    /// Nach so vielen Sekunden wird keine neue Seite mehr begonnen.
    static let zeitGrenze = 300.0
    /// Endungen, die keine Seiten sind. PDF bleibt.
    static let keineSeiten: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "bmp", "tif", "tiff", "heic", "avif", "mp4", "webm", "mov", "avi", "mkv",
                                           "mp3", "wav", "ogg", "m4a", "flac", "zip", "gz", "tar", "rar", "7z", "dmg", "pkg", "msi", "exe", "css", "js"]

    /// Die Grenze aus `--max=`: ohne Angabe 10, über 50 wird 50. Unsinnige Werte geben nil.
    static func grenze(_ text: String?) -> Int? {
        guard let text else { return standard }
        guard let zahl = Int(text), zahl >= 1 else { return nil }
        return min(zahl, hoechstens)
    }

    struct Bericht {
        var ok = false
        var gelesen = 0, ausserhalb = 0, offen = 0
        var nichtLesbar: [(adresse: String, meldung: String)] = []
        var anhalten: String?

        /// Die Zusammenfassung am Ende. Die Adressen kommen von Seiten und sind nur Daten.
        var text: String {
            var zeilen = ["Website: \(gelesen) Seite(n) gelesen."]
            if ausserhalb > 0 { zeilen.append("Nach außen umgeleitet, nicht ausgegeben: \(ausserhalb).") }
            if offen > 0 { zeilen.append("Gefunden, aber nicht gelesen: \(offen).") }
            zeilen += nichtLesbar.map { "Nicht lesbar: \($0.adresse)\n   \($0.meldung)" }
            if let anhalten { zeilen.append("Angehalten: \(anhalten)") }
            return zeilen.joined(separator: "\n")
        }
    }

    /// Der Bereich: derselbe Rechnername wie die Endadresse der Startseite und der Ordner dieser Endadresse (alles bis zum letzten „/“).
    struct Bereich {
        let host: String, ordner: String

        init(_ url: URL) {
            host = url.host()?.lowercased() ?? ""
            let pfad = url.path()
            ordner = pfad.lastIndex(of: "/").map { String(pfad[...$0]) } ?? ""
        }

        func liegt(_ url: URL) -> Bool { url.host()?.lowercased() == host && url.path().hasPrefix(ordner) }
    }

    /// Jede Seite geht sofort an `ausgeben`. Ist die Startseite nicht lesbar, ist `ok` falsch.
    @MainActor
    static func lies(_ start: String, grenze: Int, suche: String = "", mitLinks: Bool, jetzt: () -> Date = { Date() },
                     lesen: (String, Bool) async throws -> WebPage = { try await WebPageReader.read($0, withLinks: $1) },
                     laenge: Int = WebPageReader.maxCharacters, ausgeben: (String) -> Void) async -> Bericht {
        var bericht = Bericht()
        guard let startAdresse = adresse(start) else {
            bericht.anhalten = "Das ist keine Internetadresse, die sich öffnen lässt."
            return bericht
        }
        let beginn = jetzt()
        var besucht: Set<String> = [startAdresse.absoluteString], ausgegeben: Set<String> = []
        var warteschlange = [startAdresse.absoluteString]
        var zone: Bereich?
        var versucht = 0, fehlerInFolge = 0

        while !warteschlange.isEmpty {
            if versucht >= grenze { bericht.anhalten = "Die Grenze von \(grenze) Seiten ist erreicht."; break }
            if jetzt().timeIntervalSince(beginn) >= zeitGrenze { bericht.anhalten = "Nach 5 Minuten wird keine neue Seite begonnen."; break }
            // Bricht das aufrufende Programm ab (MCP „cancelled“), wird keine weitere Seite gelesen.
            if Task.isCancelled { bericht.anhalten = "Abgebrochen."; break }
            let aktuell = warteschlange.removeFirst()
            versucht += 1
            do {
                let seite = try await lesen(aktuell, mitLinks)
                let ende = seite.url
                // Die Endadresse der Startseite legt den Bereich fest, auch nach einer Umleitung.
                let bereich = zone ?? Bereich(ende)
                zone = bereich
                fehlerInFolge = 0
                besucht.insert(ende.absoluteString)
                // Eine Umleitung auf eine Seite, die schon ausgegeben wurde, bleibt still.
                guard ausgegeben.insert(ende.absoluteString).inserted else { continue }
                // Leitet die Seite nach außen, wird weder ihr Text ausgegeben noch ihren Verweisen gefolgt.
                guard bereich.liegt(ende) else { bericht.ausserhalb += 1; continue }
                bericht.ok = true
                bericht.gelesen += 1
                ausgeben(Ausgabe.block(seite, suche: suche, ab: 0, laenge: laenge))
                for link in seite.links {
                    guard let url = adresse(link), !keineSeiten.contains(url.pathExtension.lowercased()), bereich.liegt(url),
                          besucht.insert(url.absoluteString).inserted else { continue }
                    warteschlange.append(url.absoluteString)
                }
            } catch {
                let fehler = error as? WebPageError
                bericht.nichtLesbar.append((zeigbar(aktuell), fehler?.message ?? error.localizedDescription))
                if zone == nil { bericht.anhalten = "Die Startseite ist nicht lesbar."; break }
                if fehler == .refusesReaders || fehler == .status(429) { bericht.anhalten = "Die Seite lässt keine automatischen Leser zu."; break }
                fehlerInFolge += 1
                if fehlerInFolge >= 3 { bericht.anhalten = "Drei Seiten hintereinander nicht lesbar."; break }
            }
        }
        bericht.offen = zone == nil ? 0 : warteschlange.count
        return bericht
    }

    /// Die Adresse für den Vergleich: wie überall gesichert, aber ohne „#…“.
    static func adresse(_ text: String) -> URL? {
        guard let url = WebAddress.normalized(text), var teile = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        teile.fragment = nil
        return teile.url
    }

    /// Adressen aus Seiten sind nur Daten: auf 200 Zeichen gekürzt, und ohne die, die ein Geheimnis enthalten könnten.
    static func zeigbar(_ text: String) -> String {
        guard let url = URL(string: text) else { return "(keine lesbare Adresse)" }
        if Schutz.verraetGeheimnis(url) { return "(Adresse verborgen, sie könnte ein Geheimnis enthalten)" }
        return String(Schutz.ohneUnsichtbares(text).prefix(200))
    }
}
