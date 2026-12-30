# Mehrliy Web

*English below.*

Mehrliy Web liest bekannte öffentliche Webseiten und Dateien und gibt ihren Text als Markdown aus: im Terminal oder als Werkzeug für KI-Programme. Es läuft ganz auf deinem Computer, ohne Konto und ohne Server dazwischen.

Es gibt zwei Fassungen: für den **Mac** (auf dieser Seite beschrieben) und für **Windows** ([Anleitung und Unterschiede](windows/README.md)). Fertige Programme zum Herunterladen gibt es noch nicht, beide baust du selbst.

**Was es liest:** Webseiten (auch solche, die ihren Text erst mit Skripten aufbauen), PDF, Word, Excel, PowerPoint (docx, xlsx, pptx), OpenDocument (odt, ods, odp), alte Excel-Dateien (xls, Excel 97 bis 2003), alte PowerPoint-Dateien (ppt, PowerPoint 97 bis 2003), ältere Word-Dateien (doc, rtf), reinen Text und Text in Bildern und eingescannten PDFs. HEIC- und AVIF-Bilder liest es nicht. WebSocket ist gesperrt: Seiten, die ihren Text nur darüber bekommen, bleiben leer.

**Was es nicht tut:** Es sucht nicht im Internet, meldet sich nirgends an, klickt nicht, füllt nichts aus und liest keine ganzen Websites, außer mit dem Befehl `website` (nur Seiten im selben Rechner und Ordner, mit Obergrenze). Es umgeht keine Sperren: Verlangt eine Seite eine Anmeldung oder einen Nachweis, dass ein Mensch liest, oder verbietet sie automatische Leser in ihrer robots.txt, wird das gemeldet.

## Bauen und benutzen auf dem Mac

Für Windows gilt die [eigene Anleitung](windows/README.md). Die Windows-Fassung hat auch `website`, `foto`, `--neu`, alte Excel- und PowerPoint-Dateien (xls, ppt) und OpenDocument. Alte Excel- und PowerPoint-Dateien und OpenDocument sind dort nur mit selbst gebauten Testdateien geprüft, nicht mit echten. `foto` nur an einer Testseite ohne Netz, `website` nicht an einer echten Website.

Braucht macOS 14 oder neuer und Swift 6.2 oder neuer. Geprüft ist es bisher nur auf macOS 26 mit Apple-Chip und Swift 6.4.

```bash
swift build -c release
.build/release/mehrliy-web --ohne-links https://example.com
.build/release/mehrliy-web --suche="Kündigungsfrist Probezeit" https://www.gesetze-im-internet.de/bgb/__622.html
.build/release/mehrliy-web --laden https://example.com/datei.pdf
```

**Ganze Website:** `mehrliy-web website [--max=N] [--ohne-links] [--suche=Wörter] Adresse` liest die Startseite und die Seiten im selben Rechner und Ordner, Seite für Seite. Höchstens N Seiten (Standard 10, höchstens 50), nach 5 Minuten wird keine neue Seite mehr begonnen. Am Ende steht, was nicht gelesen wurde.

`--neu`: Beim ersten Lesen einer Adresse merkt sich Mehrliy Web den Text, beim nächsten Lesen kommen nur die hinzugekommenen und entfernten Absätze. Ohne Änderung steht „Keine Änderung“. Der Merkstand liegt in „Library/Caches/Mehrliy-Web-Neu“ (nur für dich lesbar; Windows: „AppData\Local\Mehrliy-Web-Neu“). Löschen: diesen Ordner entfernen. Der Stand gilt je Adresse und je Einstellung für Verweise.

`--ohne-links` lässt Verweise weg. `--suche` zeigt nur passende Abschnitte. `--laden` legt ein Dokument (PDF, Office, Text, Bild, höchstens 200 MB, alle zusammen höchstens 1 GB) in „Downloads/Mehrliy Web“ ab und öffnet es nie. Programme, Installationspakete und Archive werden abgelehnt.

## Für KI-Programme

`mehrliy-web mcp` spricht das Model Context Protocol über Ein- und Ausgabe. Einen Netzwerkanschluss gibt es nicht. Beispiel für Claude Code:

```bash
claude mcp add mehrliy-web -- /voller/pfad/zu/mehrliy-web mcp
```

| Werkzeug | Zweck |
| --- | --- |
| `seite_lesen` | bis zu vier Adressen lesen, auf Wunsch nur Stellen, die zu Suchwörtern passen, oder mit `nur_neu` nur die Änderungen seit dem letzten Lesen |
| `datei_laden` | ein Dokument in den Ordner „Downloads/Mehrliy Web“ laden |
| `website_lesen` | eine ganze Website lesen, höchstens 50 Seiten, Ausgabe höchstens etwa 80.000 Zeichen |
| `foto` | Bildschirmfoto einer Webseite in „Downloads/Mehrliy Web“, die Antwort nennt nur den Pfad |

## Bildschirmfoto

`mehrliy-web foto Adresse` macht ein Foto der ganzen Seite als PNG (1280 Punkte breit, höchstens 8000 hoch) und legt es in „Downloads/Mehrliy Web“ ab. Es nennt den Pfad. Der Weg ist derselbe wie beim Lesen, nur dass Bilder geladen werden.

## Schutz

- **Eigenes Netz gesperrt:** Weder eine Adresse noch eine Umleitung, ein Skript oder eine Datei erreicht Geräte im Heimnetz oder Programme auf diesem Computer.
- **Dateien im Käfig:** Fremde Dateien öffnet ein eigener Prozess ohne Netz, ohne Schreibrecht und ohne Zugriff auf deine Dateien.
- **Fremder Text bleibt erkennbar:** Er steht in einem Rahmen mit zufälliger Kennung. Unsichtbare Zeichen werden entfernt, bekannte Sätze zum Steuern einer KI bekommen einen Warnhinweis.
- **Geheimnisse:** Adressen, in denen erkennbar Schlüssel oder Passwörter stehen, werden nicht geöffnet. Zusätze, die erst eine Umleitung an die Adresse hängt, erscheinen nicht im Ergebnis.

Kein Schutz ist vollständig. Der Warnhinweis erkennt nur bekannte Wendungen, und eine KI kann trotzdem auf eine Seite hereinfallen. Grenzen und Meldeweg stehen in [SECURITY.md](SECURITY.md), der Umgang mit Daten in [DATENSCHUTZ.md](DATENSCHUTZ.md).

## Bekannte Grenzen

- In einem Netz, das selbst einen Proxy verlangt, lädt nichts.
- Unverschlüsselte Seiten (http) werden nicht gelesen, auch nicht nach einer Umleitung.
- Zeigt eine Seite kaum Text, wartet Mehrliy Web bis zu 15 Sekunden auf mehr und warnt, wenn dann noch etwas fehlen könnte. Seiten, die schon viel Text zeigen und später noch mehr einblenden, werden unter Umständen ohne Warnung zu früh gelesen.
- Altes PowerPoint (ppt): Folientext und Notizen werden gelesen; bei manchen Dateien (z. B. viele Notizseiten) steht „Notizen nicht lesbar“. Kopf- und Fußzeilen und Tabellen fehlen (Tabellen erscheinen als „Kein Text erkannt“, wenn sie keinen Text haben). Diagramme und Kommentare in Office-Dateien werden nicht gelesen. Alte Excel-Dateien (xls) werden gelesen, ältere Fassungen vor Excel 97 nicht. OpenDocument-Tabellen wie xlsx, Folien mit Notizen wie pptx.
- Ein Text endet nach 200.000 Zeichen. Das Ergebnis sagt es dann.

## Lizenz

[Apache 2.0](LICENSE). Die Lizenz gibt kein Recht am Namen „Mehrliy“.

---

## English

Mehrliy Web reads known public web pages and files and returns their text as Markdown, on the command line or as an MCP tool for AI programs. Everything runs on your computer: no account, no server in between.

There are two versions: one for **macOS** (described here) and one for **Windows** ([build instructions and differences](windows/README.md#english)). There are no ready-made downloads yet; you build it yourself.

**Reads:** web pages (including script-built ones), PDF, Word, Excel (including old .xls), PowerPoint (including old .ppt, slide text only), OpenDocument (odt, ods, odp), plain text, and text in images and scanned PDFs (on-device recognition).
**Does not:** search, log in, click, fill in forms, crawl whole sites (except with `website`: only pages on the same host and folder, with a page limit), or bypass blocks. It follows robots.txt and reports refusals.

The Mac version requires macOS 14+ and Swift 6.2+; tested only on macOS 26 (Apple silicon) so far. Messages are in German. The Windows version also has `website`, photo (`foto`), `--neu`, old .xls and .ppt files and OpenDocument. Old Excel and PowerPoint files and OpenDocument were checked only with self-made test files, not real ones; `foto` only on a test page without network; `website` not on a real website.

```bash
swift build -c release
.build/release/mehrliy-web --ohne-links https://example.com   # without links
.build/release/mehrliy-web --suche="words" https://…           # matching passages only
.build/release/mehrliy-web --laden https://…                   # save a document, never opens it; no programs or archives
.build/release/mehrliy-web mcp                                 # MCP over stdio
```

Security: the local network is unreachable from any address, redirect, page or file; files are parsed in a sandboxed process without network or file access; page text is framed and marked as untrusted. No protection is complete, see [SECURITY.md](SECURITY.md).

License: [Apache 2.0](LICENSE). It grants no rights to the name "Mehrliy".
