# Textmenge: Mehrliy Web gegenüber anderen Werkzeugen

Stand: 30.12.2026 (UTC, Lauf zwischen 00:02 und 00:08)

## Methode

- Ausgewählt nach Art der Seite, vorab festgelegt (nicht nach Ergebnis): Lexikon (2), Behörde (2), Technik-Doku (2), Shop (1), Forschung (1). Eine Nachrichtenseite steht in der Messliste nicht, daher keine Nachricht in dieser Stichprobe. Die Messliste ist nicht veröffentlicht, sie enthält Textstücke fremder Seiten.
- Eine Messung pro Seite, kein Mittelwert über mehrere Läufe.
- Keine Ausgaben auf die Platte geschrieben; gezählt wurde über Pipes und Variablen im Speicher.

### Befehle

Mehrliy Web (Projektordner `.build/release/mehrliy-web`):

```
mehrliy-web "<Adresse>"
mehrliy-web --ohne-links "<Adresse>"
```

Zählung: Python 3 (Modus `-I`) liest die Ausgabe von stdin bzw. aus der Pipe; Zeichen = `len(text)`, Wörter = `len(text.split())`.

Rohes HTML:

```
curl -sL --max-time 60 "<Adresse>" | wc -c
```

Sichtbarer Text, Browser: Playwright, `document.body.innerText` nach `goto`; Zählung in der Seite (Zeichen = `length`, Wörter = Split an Leerraum).

Firecrawl: `firecrawl_scrape` mit `formats: ["markdown"]`, `onlyMainContent: true`, genau ein Abruf je Seite. Verbrauch: 8 Guthaben (1 je Seite). Zählung nur bei zwei Seiten möglich (siehe unten).

Textstück-Prüfung (nur Mehrliy und, wo möglich, Firecrawl): Die Textstücke aus der Messliste werden nur nach Wörtern verglichen.

## Tabelle

Zeichen / Wörter. Mehrliy "mit Links" enthält Link-Adressen im Text; für den Vergleich ist "ohne Links" die bessere Zahl.

| Seite | Art | Mehrliy mit Links | Mehrliy ohne Links | Rohes HTML (Bytes) | Sichtbarer Text (Browser) | Firecrawl (Markdown) | Textstücke Mehrliy ohne Links | Textstücke Firecrawl |
|---|---|---|---|---|---|---|---|---|
| de.wikipedia.org/wiki/Echte_Kamille | Lexikon | 69 626 / 5 404 | 38 348 / 5 280 | 332 438 | 40 522 / 5 458 | 81 558 / 5 765 | 3 von 3 | nicht geprüft |
| en.wikipedia.org/wiki/Web_browser | Lexikon | 44 630 / 3 299 | 20 254 / 3 224 | 421 792 | 20 347 / 3 132 | 54 438 / 3 666 | 3 von 3 | nicht geprüft |
| umweltbundesamt.de/themen/luft/luftqualitaet | Behörde | 5 745 / 558 | 4 466 / 558 | 243 206 | 4 618 / 562 | nicht gezählt | 3 von 3 | nicht geprüft |
| bfdi.bund.de/DE/Home/home_node.html | Behörde | 11 136 / 848 | 6 753 / 848 | 178 794 | 6 867 / 795 | nicht gezählt | 3 von 3 | nicht geprüft |
| react.dev/learn | Technik-Doku | 15 751 / 2 252 | 13 886 / 2 252 | 245 584 | 13 326 / 2 045 | nicht gezählt | 3 von 3 | nicht geprüft |
| developer.mozilla.org/de/docs/Web/HTML | Technik-Doku | 15 072 / 1 134 | 8 852 / 1 131 | 207 091 | 9 420 / 1 193 | nicht gezählt | 3 von 3 | nicht geprüft |
| ikea.com/de/de/customer-service/returns-claims/ | Shop | 12 512 / 1 561 | 11 035 / 1 561 | 976 844 | 7 500 / 1 011 | nicht gezählt | 3 von 3 | nicht geprüft |
| arxiv.org/abs/1706.03762 | Forschung | 6 015 / 503 | 3 265 / 494 | 43 071 | 3 301 / 498 | nicht gezählt | 3 von 3 | nicht geprüft |

Firecrawl: Bei zwei Seiten (Echte Kamille, Web browser) ist die Ausgabe als Datei vorhanden und wurde gezählt. Bei den übrigen sechs kam die Ausgabe direkt in den Gesprächsverlauf; sie ließ sich nicht zählen. Diese Felder bleiben leer, statt zu schätzen.

Mehrliy Zeitbedarf je Abruf: 1,1 bis 2,0 Sekunden (ein Lauf).

## Textstücke

Die Spalte zählt, wie viele der vorgegebenen Textstücke aus der Messliste in der Ausgabe stehen, verglichen wie in der Messliste nur nach Wörtern (ohne Satzzeichen). Für Firecrawl wurde das nicht geprüft.

## Fazit

1. Bei Wortzahl ohne Links liegt Mehrliy bei fünf von acht Seiten innerhalb von 6 % des sichtbaren Browsertexts; react.dev weicht um etwa 10 % ab (2 252 gegenüber 2 045). Ausreißer: IKEA, 1 561 gegenüber 1 011 Wörtern (etwa 54 % mehr). Woher die Mehrwörter kommen, ist nicht geprüft.
2. Mit Link-Adressen wächst Mehrliys Ausgabe bei Wikipedia stark (Echte Kamille: 69 626 gegenüber 38 348 Zeichen). Für den Kontext einer KI ist die Zahl "mit Links" deshalb irreführend, wenn man sie als Textmenge nennt.
3. Bei den zwei Seiten, die Firecrawl zählbar lieferte, gab Firecrawl mehr Text aus als Mehrliy ohne Links: Echte Kamille 5 765 gegenüber 5 280 Wörter; Web browser 3 666 gegenüber 3 224 Wörtern. Auch bei den Zeichen (mit Links) lag Firecrawl vorn. Das heißt: Andere liefern hier mehr Text. Bei den übrigen sechs Seiten konnten wir Firecrawl nicht zählen; ein Urteil dafür gibt es nicht.
4. Rohes HTML ist um ein Vielfaches größer (bis fast 1 MB bei IKEA). Das ist Gerüst, kein Text, und deshalb kein sinnvoller Maßstab.
5. Die Stichprobe ist klein: acht Seiten, eine Messung, keine Nachrichtenseite, nur Lexikon und Behörde doppelt vertreten. Eine Aussage über "alle Seiten" ist daraus nicht ableitbar.
6. Nicht gemessen: Firecrawl-Wortzahl bei sechs Seiten, Textstück-Prüfung bei Firecrawl und Browser, Mehrliy-Lauf mit Zeitgrenze, andere Werkzeuge außer den genannten.
