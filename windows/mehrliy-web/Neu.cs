using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace MehrliyWeb;

/// <summary>„Was ist neu?“: merkt den Text einer Seite je Adresse. Nur mit `--neu` oder `nur_neu`. Beim nächsten Mal kommen nur die hinzugekommenen
/// und entfernten Absätze. Der Merkstand liegt nur auf diesem PC. Entspricht Neu.swift auf dem Mac.</summary>
static class Neu
{
    /// <summary>Höchstens so viele Stände und Bytes insgesamt; das Älteste fällt zuerst weg. Ein einzelner Stand darüber wird nicht gemerkt.</summary>
    const int hoechstensDateien = 200, hoechstensJeDatei = 1_000_000;
    const long hoechstensBytes = 50_000_000;

    public sealed record Stand(DateTimeOffset Zeit, List<string> Absaetze);
    public sealed record Ergebnis(Seite Seite, string Inhalt, List<string> Hinweise);

    /// <summary>Der Merkordner: %LOCALAPPDATA%\Mehrliy-Web-Neu. Nur der Nutzer dieses PCs hat ihn (ANNAHME: Standardrechte von Windows).</summary>
    public static string Ordner() => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Mehrliy-Web-Neu");

    /// <summary>Der Dateiname ist ein Hash der Adresse, die Adresse selbst steht nicht im Namen.</summary>
    public static string Datei(string adresse, bool mitLinks, string ordner)
    {
        var schluessel = $"{mitLinks} {Adressen.Normal(adresse)?.AbsoluteUri ?? adresse}";
        return Path.Combine(ordner, Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(schluessel))).ToLowerInvariant() + ".json");
    }

    /// <summary>Absätze sind durch Leerzeilen getrennt. Leere fallen weg.</summary>
    public static List<string> Absaetze(string text) => text.Split("\n\n").Select(a => a.Trim()).Where(a => a != "").ToList();

    /// <summary>Nur Mengen zählen: Umgestellte Absätze sind keine Änderung.</summary>
    public static (List<string> Hinzu, List<string> Weg) Vergleich(List<string> alt, List<string> neu)
    {
        var altMenge = alt.ToHashSet();
        var neuMenge = neu.ToHashSet();
        return (neu.Where(a => !altMenge.Contains(a)).Distinct().ToList(), alt.Where(a => !neuMenge.Contains(a)).Distinct().ToList());
    }

    static string Text(List<string> hinzu, List<string> weg)
    {
        var teile = new List<string>();
        if (hinzu.Count > 0) teile.Add(string.Join("\n\n", new[] { T("Neu hinzugekommen:", "Newly added:") }.Concat(hinzu)));
        if (weg.Count > 0) teile.Add(string.Join("\n\n", new[] { T("Entfernt:", "Removed:") }.Concat(weg)));
        return string.Join("\n\n", teile);
    }

    /// <summary>Liest die Seite und vergleicht sie mit dem Merkstand. Ein Lesefehler wirft, dann bleibt der Stand unverändert.
    /// Eine unfertige Seite wird verglichen, aber nicht gemerkt. `lesen` ist nur für Prüfungen ohne Netz.</summary>
    public static async Task<Ergebnis> Lies(string adresse, bool mitLinks, CancellationToken ende = default, string? ordner = null, DateTimeOffset? jetzt = null,
        Func<string, bool, Task<Seite>>? lesen = null)
    {
        ordner ??= Ordner();
        var seite = await (lesen is null ? Browser.Lies(adresse, mitLinks, ende) : lesen(adresse, mitLinks));
        var pfad = Datei(adresse, mitLinks, ordner);
        var neu = Absaetze(seite.Text);
        var hinweise = new List<string>();
        string inhalt;
        if (Laden(pfad) is { } alt)
        {
            var stand = alt.Zeit.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
            var (hinzu, weg) = Vergleich(alt.Absaetze, neu);
            if (hinzu.Count == 0 && weg.Count == 0)
            {
                inhalt = "";
                hinweise.Add(T($"Keine Änderung seit dem Stand vom {stand}.", $"No change since the state of {stand}."));
            }
            else
            {
                inhalt = Text(hinzu, weg);
                hinweise.Add(T($"Änderungen seit dem Stand vom {stand}: {hinzu.Count} neu, {weg.Count} entfernt.", $"Changes since the state of {stand}: {hinzu.Count} new, {weg.Count} removed."));
            }
        }
        else
        {
            inhalt = seite.Text;
            hinweise.Add(T("Zum ersten Mal gemerkt. Beim nächsten Mal kommen nur die Änderungen.", "Remembered for the first time. Next time only the changes come."));
        }
        if (seite.Unruhig) hinweise.Add(T("Stand nicht gemerkt: Die Seite war noch in Bewegung.", "State not remembered: the page was still changing."));
        else
        {
            try { Sichern(new Stand(jetzt ?? DateTimeOffset.UtcNow, neu), pfad, ordner); }
            catch (Exception f) when (f is LeseFehler or IOException or UnauthorizedAccessException)
            {
                // Nur die eigene Meldung oder der Name der Art: Im Wortlaut könnte ein Satz an die KI stehen.
                hinweise.Add(T("Stand nicht gemerkt: ", "State not remembered: ") + (f is LeseFehler l ? l.Message : f.GetType().Name));
            }
        }
        return new(seite, inhalt, hinweise);
    }

    static Stand? Laden(string datei)
    {
        try { return File.Exists(datei) ? JsonSerializer.Deserialize<Stand>(File.ReadAllBytes(datei)) : null; }
        catch (Exception f) when (f is IOException or UnauthorizedAccessException or JsonException or NotSupportedException) { return null; }
    }

    /// <summary>Schreibt den Stand ganz oder gar nicht, dann räumt er die ältesten Stände weg.</summary>
    public static void Sichern(Stand stand, string datei, string ordner, int dateien = hoechstensDateien, long bytes = hoechstensBytes)
    {
        var daten = JsonSerializer.SerializeToUtf8Bytes(stand);
        if (daten.Length > hoechstensJeDatei) throw new LeseFehler(Grund.Datei, T("Der Stand ist zu groß und wird nicht gemerkt.", "The state is too large and is not remembered."));
        Vorbereiten(ordner);
        var zwischen = datei + ".tmp";
        File.WriteAllBytes(zwischen, daten);
        File.Move(zwischen, datei, overwrite: true);
        Aufraeumen(ordner, dateien, bytes);
    }

    static void Vorbereiten(string ordner)
    {
        // Ein Link könnte den Stand an einen fremden Ort lenken.
        if (new DirectoryInfo(ordner) is { Exists: true, LinkTarget: not null }) throw new LeseFehler(Grund.Datei, T("Der Merkordner ist ein Link und wird nicht benutzt.", "The remembering folder is a link and is not used."));
        Directory.CreateDirectory(ordner);
    }

    /// <summary>Entfernt die ältesten Stände, bis Anzahl und Größe passen.</summary>
    static void Aufraeumen(string ordner, int dateien, long bytes)
    {
        var anzahl = 0;
        long summe = 0;
        foreach (var eintrag in new DirectoryInfo(ordner).EnumerateFiles("*.json").OrderByDescending(x => x.LastWriteTimeUtc).ToList())
        {
            anzahl++;
            summe += eintrag.Length;
            if (anzahl > dateien || summe > bytes) try { eintrag.Delete(); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }
}
