import AppKit

// Mehrliy Web im Terminal: liest öffentliche Webseiten und PDF-Dateien mit `WebPageReader`.

let hilfe = """
Aufruf: mehrliy-web [--ohne-links] [--neu] [--suche=Wörter] Adresse [Adresse …]
        mehrliy-web --laden Adresse [Adresse …]
        mehrliy-web website [--max=N] [--ohne-links] [--suche=Wörter] Adresse
        mehrliy-web foto Adresse
        mehrliy-web mcp
Öffnet öffentliche Webseiten unsichtbar und gibt ihren Text als Markdown aus. Rückgabewert 1, wenn eine Seite nicht lesbar war.
`foto` macht ein Bildschirmfoto der ganzen Seite als PNG in „Downloads/Mehrliy Web“ und nennt den Pfad.
Liest auch PDF, Word, Excel, PowerPoint und Text in Bildern. `--suche` zeigt nur passende Abschnitte.
`--laden` legt Dateien in „Downloads/Mehrliy Web“ ab, ohne sie zu öffnen.
`--neu` merkt den Text je Adresse (nur auf diesem Mac) und zeigt beim nächsten Lesen nur die Änderungen. Löschen: Ordner „Library/Caches/Mehrliy-Web-Neu“.
`website` liest die Startseite und die Seiten im selben Ordner, höchstens N Seiten (Standard 10, höchstens 50), nur auf diesem Mac.
Mit `mcp` ist es ein Werkzeug für KI-Programme (Model Context Protocol über Ein- und Ausgabe): seite_lesen, datei_laden, website_lesen, foto.
"""

let argumente = Array(CommandLine.arguments.dropFirst())
if argumente == ["--datei-lesen"] { Datei.imKaefig() }
let istWebsite = argumente.first == "website", istFoto = argumente.first == "foto"
let adressen = argumente.dropFirst(istWebsite || istFoto ? 1 : 0).filter { !$0.hasPrefix("--") }
let schalter = istWebsite ? ["--ohne-links"] : istFoto ? [] : ["--ohne-links", "--laden", "--neu"]
let unbekannt = argumente.filter { $0.hasPrefix("--") && !schalter.contains($0) && !(!istFoto && $0.hasPrefix("--suche=")) && !(istWebsite && $0.hasPrefix("--max=")) }
let grenze = Website.grenze(argumente.first { $0.hasPrefix("--max=") }.map { String($0.dropFirst(6)) })
guard !adressen.isEmpty, unbekannt.isEmpty, !istWebsite || (adressen.count == 1 && grenze != nil), !istFoto || adressen.count == 1,
      !(argumente.contains("--neu") && argumente.contains("--laden")) else {
    print(hilfe)
    exit(argumente == ["--hilfe"] ? 0 : 2)
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
// Ohne Fenster würde macOS das Programm nach einer Weile ausbremsen.
let wach = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Webseiten lesen")
if argumente == ["mcp"] {
    MCP.starten()
} else {
    Task { @MainActor in
        if istWebsite {
            let suche = argumente.first { $0.hasPrefix("--suche=") }?.dropFirst(8) ?? ""
            let bericht = await Website.lies(adressen[0], grenze: grenze ?? Website.standard, suche: String(suche), mitLinks: !argumente.contains("--ohne-links"), ausgeben: { print($0 + "\n") })
            print(bericht.text)
            fflush(stdout)
            exit(bericht.ok ? 0 : 1)
        }
        if istFoto {
            let bericht = await Foto.mache(adressen[0])
            print(bericht.text + "\n")
            fflush(stdout)
            exit(bericht.ok ? 0 : 1)
        }
        var ergebnisse: [(text: String, ok: Bool)] = []
        if argumente.contains("--laden") {
            for adresse in adressen { ergebnisse.append(await Ausgabe.laden(adresse)) }
        } else {
            let suche = argumente.first { $0.hasPrefix("--suche=") }?.dropFirst(8) ?? ""
            ergebnisse = await Ausgabe.lies(adressen, mitLinks: !argumente.contains("--ohne-links"), suche: String(suche), neu: argumente.contains("--neu"))
        }
        for ergebnis in ergebnisse { print(ergebnis.text + "\n") }
        fflush(stdout)
        exit(ergebnisse.allSatisfy(\.ok) ? 0 : 1)
    }
}
app.run()
