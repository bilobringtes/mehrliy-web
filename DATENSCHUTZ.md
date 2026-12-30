# Datenschutz

Mehrliy Web läuft auf deinem Computer. Es gibt keinen Server des Anbieters, keine Nutzungsmessung und keine Meldung an den Anbieter.

- **Webseiten, die du liest,** sehen wie bei jedem Browser deine Internetadresse, die Uhrzeit und den Namen `Mehrliy-Web`. Seiten können beim Lesen Teile von weiteren Anbietern nachladen. Cookies bleiben nur bis zum Ende des Lesens.
- **Fotos (`foto`):** Dafür werden die Bilder der Seite geladen, auch von fremden Servern; dort kommt deine Internetadresse an. Beim Lesen werden keine Bilder geladen.
- **robots.txt:** Vor dem ersten Lesen einer Website wird diese Datei dort abgerufen.
- **Zwischenspeicher:** Gelesene Texte bleiben im Arbeitsspeicher, nie auf der Festplatte. Nach fünf Minuten werden sie nicht mehr benutzt und beim nächsten Lesen entfernt, spätestens beim Beenden. Unter Windows legt der Browser beim Lesen einen Zwischenordner an, der danach gelöscht wird.
- **Microsoft (nur Windows):** Die Windows-Fassung nutzt den Browserkern von Microsoft Edge (WebView2). Er sendet Diagnosedaten an Microsoft. Wie viel, legst du in Windows unter „Datenschutz und Sicherheit“ bei „Diagnose und Feedback“ fest. Mehrliy Web schaltet die Prüfung jeder Adresse bei Microsoft (SmartScreen) und das Senden von Absturzberichten des Browsers ab. Näheres steht [bei Microsoft](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/data-privacy).
- **Was ist neu (`--neu` oder `nur_neu`):** Dann wird der Text der gelesenen Seite auf der Festplatte gemerkt, und zwar im Ordner „Library/Caches/Mehrliy-Web-Neu“ in deinem Benutzerordner (Mac). Unter Windows liegt er in „AppData\Local\Mehrliy-Web-Neu“ im Benutzerordner. Der Dateiname ist ein Hash der Adresse, nicht die Adresse selbst. Die Dateien sind nur für dich lesbar, höchstens 200 Stände und 50 MB, das Älteste fällt zuerst weg. Löschen: den Ordner entfernen. Ohne diesen Schalter wird nichts gemerkt.
- **Dateien** werden nur mit `--laden` oder `datei_laden` gespeichert, in „Downloads/Mehrliy Web“. Das Betriebssystem merkt sich dazu, woher sie kommen.
- **Texterkennung** läuft auf deinem Computer.
- **KI-Programme:** Benutzt ein KI-Programm Mehrliy Web, bekommt es den gelesenen Text. Was es damit macht, regelt dessen Anbieter.

Wer mit Mehrliy Web personenbezogene Daten anderer verarbeitet, ist dafür selbst verantwortlich.
