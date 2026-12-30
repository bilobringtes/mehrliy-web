using System.Diagnostics;

namespace MehrliyWeb;

/// <summary>Liest eine ganze Website: die Startseite und die Seiten, die sie verlinkt, im selben Rechner und Ordner. Seite für Seite, nie mehr als die Grenze an Abrufen.
/// Jede Seite läuft über `Browser.Lies`, also gelten Heimnetz-Schutz, Adressprüfung und robots.txt wie überall. Entspricht Website.swift auf dem Mac.</summary>
static class Website
{
    public const int Standard = 10, Hoechstens = 50;
    /// <summary>Nach so vielen Sekunden wird keine neue Seite mehr begonnen.</summary>
    const double zeitGrenze = 300;
    /// <summary>Endungen, die keine Seiten sind. PDF bleibt.</summary>
    static readonly HashSet<string> keineSeiten = ["png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "bmp", "tif", "tiff", "heic", "avif", "mp4", "webm", "mov", "avi", "mkv",
        "mp3", "wav", "ogg", "m4a", "flac", "zip", "gz", "tar", "rar", "7z", "dmg", "pkg", "msi", "exe", "css", "js"];

    /// <summary>Die Grenze aus `--max=`: ohne Angabe 10, über 50 wird 50. Unsinnige Werte geben null.</summary>
    public static int? Grenze(string? text)
    {
        if (text is null) return Standard;
        return int.TryParse(text, out var zahl) && zahl >= 1 ? Math.Min(zahl, Hoechstens) : null;
    }

    public sealed class Bericht
    {
        public bool Ok;
        public int Gelesen, Ausserhalb, Offen;
        public readonly List<(string Adresse, string Meldung)> NichtLesbar = [];
        public string? Anhalten;

        /// <summary>Die Zusammenfassung am Ende. Die Adressen kommen von Seiten und sind nur Daten.</summary>
        public string Text()
        {
            var zeilen = new List<string> { T($"Website: {Gelesen} Seite(n) gelesen.", $"Website: {Gelesen} page(s) read.") };
            if (Ausserhalb > 0) zeilen.Add(T($"Nach außen umgeleitet, nicht ausgegeben: {Ausserhalb}.", $"Redirected outside, not output: {Ausserhalb}."));
            if (Offen > 0) zeilen.Add(T($"Gefunden, aber nicht gelesen: {Offen}.", $"Found but not read: {Offen}."));
            zeilen.AddRange(NichtLesbar.Select(n => $"{T("Nicht lesbar", "Not readable")}: {n.Adresse}\n   {n.Meldung}"));
            if (Anhalten is not null) zeilen.Add(T($"Angehalten: {Anhalten}", $"Stopped: {Anhalten}"));
            return string.Join("\n", zeilen);
        }
    }

    /// <summary>Der Bereich: derselbe Rechnername wie die Endadresse der Startseite und der Ordner dieser Endadresse (alles bis zum letzten „/“).</summary>
    sealed class Bereich(Uri ende)
    {
        readonly string host = ende.Host.ToLowerInvariant();
        readonly string ordner = ende.AbsolutePath[..(ende.AbsolutePath.LastIndexOf('/') + 1)];

        public bool Liegt(Uri url) => url.Host.ToLowerInvariant() == host && url.AbsolutePath.StartsWith(ordner, StringComparison.Ordinal);
    }

    /// <summary>Jede Seite geht sofort an `ausgeben`. Ist die Startseite nicht lesbar, ist `Ok` falsch. `lesen` ist nur für Prüfungen ohne Netz.</summary>
    public static async Task<Bericht> Lies(string start, int grenze, string suche, bool mitLinks, Action<string> ausgeben, int laenge = Seite.Hoechstens, CancellationToken ende = default,
        Func<string, bool, Task<Seite>>? lesen = null)
    {
        var bericht = new Bericht();
        if (Adresse(start) is not { } startAdresse)
        {
            bericht.Anhalten = T("Das ist keine Internetadresse, die sich öffnen lässt.", "This is not a web address that can be opened.");
            return bericht;
        }
        var beginn = Stopwatch.GetTimestamp();
        var besucht = new HashSet<string> { startAdresse.AbsoluteUri };
        var ausgegeben = new HashSet<string>();
        var warteschlange = new Queue<string>();
        warteschlange.Enqueue(startAdresse.AbsoluteUri);
        Bereich? zone = null;
        int versucht = 0, fehlerInFolge = 0;

        while (warteschlange.Count > 0)
        {
            if (versucht >= grenze) { bericht.Anhalten = T($"Die Grenze von {grenze} Seiten ist erreicht.", $"The limit of {grenze} pages is reached."); break; }
            if (Stopwatch.GetElapsedTime(beginn).TotalSeconds >= zeitGrenze) { bericht.Anhalten = T("Nach 5 Minuten wird keine neue Seite begonnen.", "After 5 minutes no new page is started."); break; }
            // Bricht das aufrufende Programm ab (MCP „cancelled“), wird keine weitere Seite gelesen.
            if (ende.IsCancellationRequested) { bericht.Anhalten = T("Abgebrochen.", "Cancelled."); break; }
            var aktuell = warteschlange.Dequeue();
            versucht++;
            try
            {
                var seite = lesen is null ? await Browser.Lies(aktuell, mitLinks, ende) : await lesen(aktuell, mitLinks);
                var endeAdresse = seite.Adresse;
                // Die Endadresse der Startseite legt den Bereich fest, auch nach einer Umleitung.
                var bereich = zone ??= new Bereich(endeAdresse);
                fehlerInFolge = 0;
                besucht.Add(endeAdresse.AbsoluteUri);
                // Eine Umleitung auf eine Seite, die schon ausgegeben wurde, bleibt still.
                if (!ausgegeben.Add(endeAdresse.AbsoluteUri)) continue;
                // Leitet die Seite nach außen, wird weder ihr Text ausgegeben noch ihren Verweisen gefolgt.
                if (!bereich.Liegt(endeAdresse)) { bericht.Ausserhalb++; continue; }
                bericht.Ok = true;
                bericht.Gelesen++;
                ausgeben(Ausgabe.Block(seite, suche, 0, laenge));
                foreach (var link in seite.Verweise)
                {
                    if (Adresse(link) is not { } url || keineSeiten.Contains(Endung(url)) || !bereich.Liegt(url) || !besucht.Add(url.AbsoluteUri)) continue;
                    warteschlange.Enqueue(url.AbsoluteUri);
                }
            }
            catch (Exception e)
            {
                // Nur der eigene Text der Meldung: Sonst könnte eine Seite über ihre Fehler Sätze an die KI schmuggeln.
                var meldung = e is LeseFehler f ? f.Message : T("Die Seite ließ sich nicht laden.", "The page could not be loaded.");
                bericht.NichtLesbar.Add((Zeigbar(aktuell), meldung));
                if (zone is null) { bericht.Anhalten = T("Die Startseite ist nicht lesbar.", "The start page is not readable."); break; }
                if (e is LeseFehler { Grund: Grund.KeineLeser } or LeseFehler { Status: 429 }) { bericht.Anhalten = T("Die Seite lässt keine automatischen Leser zu.", "The page does not allow automated readers."); break; }
                fehlerInFolge++;
                if (fehlerInFolge >= 3) { bericht.Anhalten = T("Drei Seiten hintereinander nicht lesbar.", "Three pages in a row not readable."); break; }
            }
        }
        bericht.Offen = zone is null ? 0 : warteschlange.Count;
        return bericht;
    }

    /// <summary>Die Adresse für den Vergleich: wie überall gesichert, aber ohne „#…“.</summary>
    public static Uri? Adresse(string text)
    {
        var url = Adressen.Normal(text);
        return url is null ? null : new Uri(url.GetLeftPart(UriPartial.Query));
    }

    static string Endung(Uri url) => Path.GetExtension(url.AbsolutePath).TrimStart('.').ToLowerInvariant();

    /// <summary>Adressen aus Seiten sind nur Daten: auf 200 Zeichen gekürzt, und ohne die, die ein Geheimnis enthalten könnten.</summary>
    static string Zeigbar(string text)
    {
        if (!Uri.TryCreate(text, UriKind.Absolute, out var url)) return T("(keine lesbare Adresse)", "(no readable address)");
        if (Schutz.VerraetGeheimnis(url)) return T("(Adresse verborgen, sie könnte ein Geheimnis enthalten)", "(address hidden, it could contain a secret)");
        var sauber = Schutz.OhneUnsichtbares(text);
        return sauber[..Seite.Schnitt(sauber, 200)];
    }
}
