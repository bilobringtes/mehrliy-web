using System.Buffers.Binary;
using System.Text;

namespace MehrliyWeb;

/// <summary>Alte PowerPoint-Dateien (PowerPoint 97 bis 2003): Folien mit ihrem Text, in der Reihenfolge der Präsentation. Aufbau nach [MS-PPT].
/// Notizen stehen wie bei pptx unter der Folie. Kopf- und Fußzeilen der Folien fehlen (shortcut: nur Text auf der Folie, bis die Angaben je Folie gelesen werden).
/// Läuft nur im Käfig.</summary>
static class Ppt
{
    /// <summary>Ein Satz: Version, Typ, Instanz, Bereich der Daten im Strom und Stelle des nächsten Satzes.</summary>
    readonly record struct Satz(int Ver, int Typ, int Instanz, int Von, int Bis, int Weiter);

    /// <summary>Null, wenn der Behälter keinen Strom „PowerPoint Document“ hat (dann ist es keine Präsentation).</summary>
    public static string? Markdown(byte[] daten)
    {
        var behaelter = new Word97.Verbund(daten);
        if (!behaelter.Hat("PowerPoint Document")) return null;
        var dok = behaelter.Ganz("PowerPoint Document");
        if (behaelter.Hat("EncryptedSummary")) throw new OfficeFehler(Datei.Fehler.Passwort);
        var benutzer = behaelter.Ganz("Current User");

        // Die neueste Fassung: Current User zeigt auf das letzte UserEditAtom, dieses auf das Verzeichnis und das Dokument.
        var edit = Le32(benutzer, 16) ?? throw Kaputt();
        var aktuell = SatzAt(dok, edit, dok.Length);
        if (aktuell.Typ != 0x0FF5) throw Kaputt();
        var docRef = Le32(dok, aktuell.Von + 16) ?? throw Kaputt();
        var karte = PersistKarte(dok, edit);
        if (!karte.TryGetValue(docRef, out var docOffset)) throw Kaputt();
        var dokument = SatzAt(dok, docOffset, dok.Length);
        if (dokument.Typ != 0x03E8) throw Kaputt();

        // Folienliste (SlideListWithText, Instanz 0) in Präsentationsreihenfolge. Text direkt dahinter gehört zur Folie davor.
        var folien = new List<(long Id, List<string> Texte)>();
        // Notizseiten: Kennung (notesIdRef der Folie) und persistIdRef des Notizcontainers (Instanz 2).
        var notizIds = new List<(long Persist, long Kennung)>();
        var gefunden = false;
        long o = dokument.Von;
        while (o < dokument.Bis)
        {
            var r = SatzAt(dok, o, dokument.Bis);
            if (r.Typ == 0x0FF0 && (r.Instanz == 0 || r.Instanz == 2))
            {
                gefunden = gefunden || r.Instanz == 0;
                long p = r.Von;
                while (p < r.Bis)
                {
                    var k = SatzAt(dok, p, r.Bis);
                    if (k.Typ == 0x03F3 && r.Instanz == 2)
                    {
                        var id = Le32(dok, k.Von) ?? throw Kaputt();
                        var kennung = Le32(dok, k.Von + 12) ?? throw Kaputt();
                        notizIds.Add((id, kennung));
                    }
                    else if (k.Typ == 0x03F3)
                    {
                        var id = Le32(dok, k.Von) ?? throw Kaputt();
                        folien.Add((id, new List<string>()));
                    }
                    else if (k.Typ is 0x0FA0 or 0x0FA8)
                    {
                        if (folien.Count == 0) throw Kaputt();
                        folien[^1].Texte.Add(Zeichen(dok, k));
                    }
                    p = k.Weiter;
                }
            }
            o = r.Weiter;
        }
        // Ohne Folienliste hat die Präsentation keine Folien (so schreibt PowerPoint eine leere Datei).
        if (!gefunden) return T("Die Präsentation hat keine Folien.", "The presentation has no slides.");

        // Notizseiten: notesIdRef der Folie (SlideAtom, Offset 16) ist die Kennung aus der Notizliste, die auf den Notizcontainer zeigt.
        var notizen = new Dictionary<long, Satz>();
        foreach (var n in notizIds)
        {
            if (!karte.TryGetValue(n.Persist, out var off)) throw Kaputt();
            var rec = SatzAt(dok, off, dok.Length);
            if (rec.Typ != 0x03F0) throw Kaputt();
            notizen[n.Kennung] = rec;
        }

        var md = new Office.Sammler();
        for (var n = 0; n < folien.Count; n++)
        {
            var (id, texte) = folien[n];
            if (!karte.TryGetValue(id, out var off)) throw Kaputt();
            var rec = SatzAt(dok, off, dok.Length);
            if (rec.Typ != 0x03EE) throw Kaputt();
            AlleText(dok, rec.Von, rec.Bis, 0, texte);
            var sec = new Office.Sammler();
            sec.Dazu(T("## Folie ", "## Slide ") + (n + 1));
            foreach (var t in texte)
                foreach (var zeile in t.Split('\r'))
                    if (IstText(zeile)) sec.Dazu(zeile.Trim(), eng: true);
            // Notizen: die Folie zeigt mit notesIdRef (SlideAtom, Offset 16) auf ihre Notizseite.
            var notiz = NotizText(dok, rec, notizen);
            if (!string.IsNullOrEmpty(notiz)) sec.Dazu(T("Notizen: ", "Notes: ") + notiz);
            // Ohne Text: sagen, statt eine leere Folie still auszugeben (Tabellen und manche Vorlagen werden nicht gelesen).
            if (texte.All(t => t.Trim() == "")) sec.Dazu(T("Kein Text erkannt.", "No text recognized."));
            md.Dazu(sec.ToString());
        }
        return Office.Tidy(md.ToString());
    }

    /// <summary>Felder wie die Foliennummer stehen als „*“ im Text und gehören nicht zum Inhalt. Leere Zeilen auch nicht.</summary>
    static bool IstText(string zeile)
    {
        var s = zeile.Trim();
        return s != "" && s != "*";
    }

    /// <summary>Text der Notizseite einer Folie, Absätze mit Leerzeichen verbunden. Nil ohne Notizseite.</summary>
    static string? NotizText(byte[] dok, Satz folie, Dictionary<long, Satz> notizen)
    {
        long o = folie.Von;
        while (o < folie.Bis)
        {
            var r = SatzAt(dok, o, folie.Bis);
            if (r.Typ == 0x03EF)
            {
                var referenz = Le32(dok, r.Von + 16);
                if (referenz is null || referenz == 0) return null;
                // Ohne gefundene Notizseite steht das in der Ausgabe, statt die ganze Datei abzulehnen.
                if (!notizen.TryGetValue(referenz.Value, out var seite)) return T("nicht lesbar", "not readable");
                var texte = new List<string>();
                AlleText(dok, seite.Von, seite.Bis, 0, texte);
                return string.Join(' ', string.Join('\r', texte).Split('\r').Select(z => z.Trim()).Where(IstText));
            }
            o = r.Weiter;
        }
        return null;
    }

    /// <summary>Verzeichnis der Teile: Nummer zu Stelle im Strom. Die neueste Fassung gewinnt, ältere Fassungen füllen nur Lücken.</summary>
    static Dictionary<long, long> PersistKarte(byte[] dok, long edit)
    {
        var karte = new Dictionary<long, long>();
        long? aktuell = edit;
        var schritte = 0;
        while (aktuell is { } o)
        {
            schritte++;
            if (schritte >= 1000) throw Kaputt();
            var e = SatzAt(dok, o, dok.Length);
            if (e.Typ != 0x0FF5) throw Kaputt();
            var vorher = Le32(dok, e.Von + 8);
            var verz = Le32(dok, e.Von + 12);
            if (vorher is null || verz is null) throw Kaputt();
            var d = SatzAt(dok, verz.Value, dok.Length);
            if (d.Typ != 0x1772) throw Kaputt();
            long q = d.Von;
            while (q < d.Bis)
            {
                var kopf = Le32(dok, q) ?? throw Kaputt();
                var anzahl = kopf >> 20;
                var basis = kopf & 0xFFFFF;
                q += 4;
                for (long i = 0; i < anzahl; i++)
                {
                    var off = Le32(dok, q) ?? throw Kaputt();
                    karte.TryAdd(basis + i, off);
                    q += 4;
                }
            }
            if (vorher.Value == 0) break;
            if (vorher.Value >= o) throw Kaputt();
            aktuell = vorher.Value;
        }
        return karte;
    }

    /// <summary>Ein Satz: Kopf mit Version, Typ und Länge (8 Bytes). Passt die Länge nicht, ist die Datei beschädigt.</summary>
    static Satz SatzAt(byte[] b, long o, long ende)
    {
        var kopf = Le16(b, o);
        var typ = Le16(b, o + 2);
        var laenge = Le32(b, o + 4);
        if (kopf is null || typ is null || laenge is null || o + 8 + laenge.Value > ende) throw Kaputt();
        var ende2 = o + 8 + laenge.Value;
        return new Satz((int)(kopf.Value & 0xF), (int)typ.Value, (int)(kopf.Value >> 4), (int)(o + 8), (int)ende2, (int)ende2);
    }

    /// <summary>Alle Textsätze unterhalb eines Bereichs, auch in Zeichnungen (Container haben Version 0xF).</summary>
    static void AlleText(byte[] dok, int von, int bis, int tiefe, List<string> aus)
    {
        if (tiefe >= 64) throw Kaputt();
        long o = von;
        while (o < bis)
        {
            var r = SatzAt(dok, o, bis);
            if (r.Ver == 0xF) AlleText(dok, r.Von, r.Bis, tiefe + 1, aus);
            else if (r.Typ is 0x0FA0 or 0x0FA8) aus.Add(Zeichen(dok, r));
            o = r.Weiter;
        }
    }

    /// <summary>Text eines Satzes: UTF-16 (0x0FA0) oder Windows-1252 (0x0FA8). Absätze bleiben als \r, Zeilenumbrüche werden Leerzeichen.</summary>
    static string Zeichen(byte[] b, Satz r)
    {
        var daten = b.AsSpan(r.Von, r.Bis - r.Von);
        string s;
        if (r.Typ == 0x0FA0)
        {
            var sb = new StringBuilder();
            for (var k = 0; k < daten.Length - 1; k += 2) sb.Append((char)(daten[k] | daten[k + 1] << 8));
            s = sb.ToString();
        }
        else
        {
            s = Word97.westlich.GetString(daten.ToArray());
        }
        var aus = new StringBuilder();
        foreach (var u in s)
        {
            if (u == '\v') aus.Append(' ');
            else if (u == '\r' || u == '\t' || u >= 0x20) aus.Append(u);
        }
        return aus.ToString();
    }

    static long? Le16(byte[] b, long o)
    {
        if (o < 0 || o > b.Length - 2) return null;
        return BinaryPrimitives.ReadUInt16LittleEndian(b.AsSpan((int)o));
    }

    static long? Le32(byte[] b, long o)
    {
        if (o < 0 || o > b.Length - 4) return null;
        return BinaryPrimitives.ReadUInt32LittleEndian(b.AsSpan((int)o));
    }

    static OfficeFehler Kaputt() => new(Datei.Fehler.Beschaedigt);
}
