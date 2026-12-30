using System.Buffers.Binary;
using System.Globalization;
using System.Text;

namespace MehrliyWeb;

/// <summary>Alte Excel-Dateien (Excel 97 bis 2003): BIFF8 in einem OLE2-Behälter. Gelesen werden Blätter, Texte, Zahlen, Datum, Wahrheitswerte und
/// Formelergebnisse. Ausgabe und Grenzen wie bei xlsx. Läuft nur im Käfig, wie alle fremden Dateien.</summary>
static class Xls
{
    /// <summary>Null, wenn der Behälter keine Arbeitsmappe hat (dann ist es z. B. ein altes Word-Dokument).</summary>
    public static string? Markdown(byte[] daten)
    {
        var behaelter = new Word97.Verbund(daten);
        if (!behaelter.Hat("Workbook") && !behaelter.Hat("Book")) return null;
        // Excel 5 („Book“) ist eine ältere Fassung, die hier nicht gelesen wird.
        if (!behaelter.Hat("Workbook")) throw new OfficeFehler(Datei.Fehler.AltesXls);
        return Office.Tidy(Office.BlaetterMd(new Biff(behaelter.Ganz("Workbook")).Lies()));
    }
}

/// <summary>Ein Satz (Record) eines BIFF8-Stroms: Art, Lage im Strom, Anfang und Länge der Daten.</summary>
readonly record struct BiffSatz(int Art, int Lage, int Anfang, int Laenge)
{
    public int Ende => Anfang + Laenge;
}

/// <summary>Die Sätze eines Arbeitsmappen-Stroms. Texte können über CONTINUE-Sätze weitergehen.</summary>
sealed class Biff
{
    /// <summary>Höchstens so viele Sätze wie hier gelesen werden, sonst gilt die Datei als beschädigt (gegen Schleifen).</summary>
    const int hoechstensSchritte = 20_000_000;

    readonly byte[] b;
    readonly List<BiffSatz> saetze = [];
    readonly Dictionary<int, int> satzNachLage = [];
    List<string> sst = [];
    bool d1904;
    readonly Dictionary<int, string> formate = [];
    readonly List<int> xfFormate = [];
    List<bool> xfDatum = [];
    int budget = hoechstensSchritte;

    public Biff(byte[] strom)
    {
        b = strom;
        var pos = 0;
        while (pos + 4 <= strom.Length)
        {
            var laenge = (int)Le(strom, pos + 2, 2)!.Value;
            if (pos + 4 + laenge > strom.Length) throw new OfficeFehler(Datei.Fehler.Beschaedigt);
            satzNachLage[pos] = saetze.Count;
            saetze.Add(new BiffSatz((int)Le(strom, pos, 2)!.Value, pos, pos + 4, laenge));
            pos += 4 + laenge;
        }
    }

    /// <summary>Die Blätter in der Reihenfolge der Mappe. Nur Tabellen, keine Diagramme.</summary>
    public List<Office.Arbeitsblatt> Lies()
    {
        if (saetze.Count == 0 || saetze[0].Art != 0x0809) throw new OfficeFehler(Datei.Fehler.Beschaedigt);
        if (W(saetze[0], 0, 2) != 0x0600) throw new OfficeFehler(Datei.Fehler.AltesXls);
        var listen = new List<(string Name, int Lage, bool Verborgen)>();
        var i = 1;
        while (i < saetze.Count && saetze[i].Art != 0x000A && saetze[i].Art != 0x0809)
        {
            var s = saetze[i];
            i++;
            switch (s.Art)
            {
                case 0x002F: // FILEPASS: verschlüsselt
                    throw new OfficeFehler(Datei.Fehler.Passwort);
                case 0x0022: // DATE1904
                    d1904 = W(s, 0, 2) == 1;
                    break;
                case 0x00FC: // SST
                {
                    var (segmente, naechster) = Fortsetzung(i - 1);
                    sst = SstLesen(segmente);
                    i = naechster;
                    break;
                }
                case 0x0085: // BOUNDSHEET
                    if (BlattKopf(s) is { } bogen) listen.Add(bogen);
                    break;
                case 0x041E: // FORMAT
                {
                    var ifmt = W(s, 0, 2);
                    if (ifmt is { } f && LangText(Fortsetzung(i - 1).Segmente, 2) is { } text) formate[(int)f] = text;
                    break;
                }
                case 0x00E0: // XF
                    xfFormate.Add((int)(W(s, 2, 2) ?? 0));
                    break;
            }
        }
        xfDatum = xfFormate.Select(ifmt => (ifmt is >= 14 and <= 22) || (ifmt is >= 45 and <= 47) || (formate.TryGetValue(ifmt, out var code) && Office.IstDatum(code))).ToList();
        var blaetter = new List<Office.Arbeitsblatt>();
        foreach (var bogen in listen)
        {
            if (!satzNachLage.TryGetValue(bogen.Lage, out var j)) throw new OfficeFehler(Datei.Fehler.Beschaedigt);
            var (gitter, gekuerzt) = LeseBlatt(j);
            blaetter.Add(new Office.Arbeitsblatt(bogen.Name, bogen.Verborgen, new SortedDictionary<int, Dictionary<int, string>>(gitter), gekuerzt));
        }
        return blaetter;
    }

    /// <summary>Lies eine Zahl aus Bytes (little endian), nil wenn es nicht passt. Höchstens vier Bytes.</summary>
    static long? Le(byte[] daten, long o, int n)
    {
        if (o < 0 || n < 1 || n > 4 || o > daten.Length - n) return null;
        long v = 0;
        for (var k = 0; k < n; k++) v |= (long)daten[o + k] << (8 * k);
        return v;
    }

    /// <summary>Eine Zahl aus den Daten eines Satzes. Nil, wenn sie nicht ganz im Satz liegt.</summary>
    long? W(BiffSatz s, int o, int n) => o >= 0 && o + n <= s.Laenge ? Le(b, s.Anfang + o, n) : null;

    /// <summary>Eine Gleitkommazahl mit acht Bytes aus den Daten eines Satzes.</summary>
    double? Dezimal(BiffSatz s, int o)
    {
        if (o < 0 || o + 8 > s.Laenge) return null;
        return BitConverter.Int64BitsToDouble(BinaryPrimitives.ReadInt64LittleEndian(b.AsSpan(s.Anfang + o)));
    }

    /// <summary>Blatt-Kopf im Globalteil: Name, Lage im Strom, sichtbar, Tabelle oder Diagramm.</summary>
    (string Name, int Lage, bool Verborgen)? BlattKopf(BiffSatz s)
    {
        var lage = W(s, 0, 4);
        var zustand = W(s, 4, 1);
        var art = W(s, 5, 1);
        if (lage is null || zustand is null || art != 0) return null;
        var l = new Lesen(b, [(s.Anfang, s.Ende)], 6);
        var cch = l.Roh(1);
        var fl = l.Roh(1);
        if (cch is null || fl is null) return null;
        var name = l.Zeichen(cch[0], (fl[0] & 1) != 0);
        if (name is null) return null;
        return (name, (int)lage.Value, (zustand.Value & 3) != 0);
    }

    /// <summary>Der Satz an Stelle i und die CONTINUE-Sätze direkt danach.</summary>
    ((int Von, int Bis)[] Segmente, int Naechster) Fortsetzung(int i)
    {
        var segmente = new List<(int Von, int Bis)> { (saetze[i].Anfang, saetze[i].Ende) };
        var j = i + 1;
        while (j < saetze.Count && saetze[j].Art == 0x003C)
        {
            segmente.Add((saetze[j].Anfang, saetze[j].Ende));
            j++;
        }
        return (segmente.ToArray(), j);
    }

    string? LangText((int Von, int Bis)[] segmente, int ab)
    {
        if (segmente[0].Bis - segmente[0].Von < ab) return null;
        return new Lesen(b, segmente, ab).Text();
    }

    /// <summary>Die Tabelle mit allen gemeinsamen Zeichenketten (SST). Fehlt ein angekündigter Eintrag, ist die Datei beschädigt.</summary>
    List<string> SstLesen((int Von, int Bis)[] segmente)
    {
        if (segmente[0].Bis - segmente[0].Von < 8) throw new OfficeFehler(Datei.Fehler.Beschaedigt);
        var anzahl = Le(b, segmente[0].Von + 4, 4) ?? throw new OfficeFehler(Datei.Fehler.Beschaedigt);
        var l = new Lesen(b, segmente, 8);
        var liste = new List<string>();
        while (liste.Count < anzahl)
        {
            var t = l.Text() ?? throw new OfficeFehler(Datei.Fehler.Beschaedigt);
            liste.Add(t);
        }
        return liste;
    }

    bool Datum(long? xf) => xf is { } x && x < xfDatum.Count && xfDatum[(int)x];

    /// <summary>Ein Blatt ab dem Satz an Stelle start: Zellen nach Zeile und Spalte, und ob etwas gekürzt wurde.</summary>
    (Dictionary<int, Dictionary<int, string>> Gitter, bool Gekuerzt) LeseBlatt(int start)
    {
        var gitter = new Dictionary<int, Dictionary<int, string>>();
        var gekuerzt = false;
        (int R, int C, int Xf)? ausstehend = null;

        void Setze(long? r, long? c, string? text)
        {
            if (r is null || c is null || string.IsNullOrEmpty(text)) return;
            if (r >= Office.hoechstensZeilen || c >= Office.hoechstensSpalten) { gekuerzt = true; return; }
            if (!gitter.TryGetValue((int)r.Value, out var zeile))
            {
                zeile = new Dictionary<int, string>();
                gitter[(int)r.Value] = zeile;
            }
            zeile[(int)c.Value] = text;
        }

        var i = start;
        while (i < saetze.Count && saetze[i].Art != 0x000A && (i == start || saetze[i].Art != 0x0809))
        {
            budget--;
            if (budget <= 0) throw new OfficeFehler(Datei.Fehler.Beschaedigt);
            var s = saetze[i];
            var vorher = ausstehend;
            ausstehend = null;
            var naechster = i + 1;
            switch (s.Art)
            {
                case 0x00FD: // LABELSST
                {
                    var idx = W(s, 6, 4);
                    if (idx is null || idx >= sst.Count) throw new OfficeFehler(Datei.Fehler.Beschaedigt);
                    Setze(W(s, 0, 2), W(s, 2, 2), sst[(int)idx.Value]);
                    break;
                }
                case 0x0204: // LABEL
                {
                    var (segmente, next) = Fortsetzung(i);
                    naechster = next;
                    if (s.Laenge >= 6) Setze(W(s, 0, 2), W(s, 2, 2), LangText(segmente, 6));
                    break;
                }
                case 0x0207: // STRING, Ergebnis einer Formel
                {
                    var (segmente, next) = Fortsetzung(i);
                    naechster = next;
                    if (vorher is { } v) Setze(v.R, v.C, LangText(segmente, 0));
                    break;
                }
                case 0x0203: // NUMBER
                {
                    var r = W(s, 0, 2);
                    var c = W(s, 2, 2);
                    var xf = W(s, 4, 2);
                    var d = Dezimal(s, 6);
                    if (r is not null && c is not null && xf is not null && d is not null) Setze(r, c, ZahlText(d.Value, Datum(xf)));
                    break;
                }
                case 0x027E: // RK
                {
                    var r = W(s, 0, 2);
                    var c = W(s, 2, 2);
                    var xf = W(s, 4, 2);
                    var rk = W(s, 6, 4);
                    if (r is not null && c is not null && xf is not null && rk is not null) Setze(r, c, ZahlText(RkWert((uint)rk.Value), Datum(xf)));
                    break;
                }
                case 0x00BD: // MULRK: je Zelle Format und RK-Zahl, am Ende die letzte Spalte
                {
                    var r = W(s, 0, 2);
                    var erste = W(s, 2, 2);
                    if (r is not null && erste is not null && s.Laenge >= 6)
                        for (var k = 0; k < (s.Laenge - 6) / 6; k++)
                        {
                            var xf = W(s, 4 + 6 * k, 2);
                            var rk = W(s, 6 + 6 * k, 4);
                            if (xf is null || rk is null) break;
                            Setze(r, erste + k, ZahlText(RkWert((uint)rk.Value), Datum(xf)));
                        }
                    break;
                }
                case 0x0205: // BOOLERR
                {
                    var r = W(s, 0, 2);
                    var c = W(s, 2, 2);
                    var wert = W(s, 6, 1);
                    var fehler = W(s, 7, 1);
                    if (r is not null && c is not null && wert is not null && fehler is not null)
                        Setze(r, c, fehler == 0 ? (wert == 1 ? T("WAHR", "TRUE") : T("FALSCH", "FALSE")) : FehlerText(wert.Value));
                    break;
                }
                case 0x0006: // FORMULA mit gespeichertem Ergebnis
                {
                    var r = W(s, 0, 2);
                    var c = W(s, 2, 2);
                    var xf = W(s, 4, 2);
                    if (r is not null && c is not null && xf is not null && s.Laenge >= 14)
                    {
                        var besonders = b[s.Anfang + 12] == 0xFF && b[s.Anfang + 13] == 0xFF;
                        var bits = Dezimal(s, 6);
                        if (!besonders && bits is not null) Setze(r, c, ZahlText(bits.Value, Datum(xf)));
                        else if (besonders)
                        {
                            switch (b[s.Anfang + 6])
                            {
                                case 0: // Text folgt im nächsten STRING-Satz
                                    ausstehend = ((int)r.Value, (int)c.Value, (int)xf.Value);
                                    break;
                                case 1:
                                    Setze(r, c, b[s.Anfang + 8] == 1 ? T("WAHR", "TRUE") : T("FALSCH", "FALSE"));
                                    break;
                                case 2:
                                    Setze(r, c, FehlerText(b[s.Anfang + 8]));
                                    break;
                            }
                        }
                    }
                    break;
                }
            }
            i = naechster;
        }
        return (gitter, gekuerzt);
    }

    /// <summary>Zahl als Text wie bei xlsx: Datum, ganze Zahl oder Gleitkommazahl. Nil bei Unendlich und NaN.</summary>
    string? ZahlText(double d, bool datum)
    {
        if (!double.IsFinite(d)) return null;
        if (datum && Office.DatumsText(d, d1904) is { } t) return t;
        return d == Math.Round(d) && Math.Abs(d) < 1e15 ? ((long)d).ToString(CultureInfo.InvariantCulture) : d.ToString(CultureInfo.InvariantCulture);
    }

    /// <summary>RK-Zahl: ganze Zahl oder Gleitkommazahl mit verkürzter Genauigkeit, bei gesetztem Bit 0 durch 100 geteilt.</summary>
    static double RkWert(uint rk)
    {
        var d = (rk & 2) != 0 ? (double)((int)rk >> 2) : BitConverter.UInt64BitsToDouble((ulong)(rk & 0xFFFFFFFC) << 32);
        return (rk & 1) != 0 ? d / 100 : d;
    }

    static string FehlerText(long code) => code switch
    {
        0x00 => "#NULL!",
        0x07 => "#DIV/0!",
        0x0F => "#VALUE!",
        0x17 => "#REF!",
        0x1D => "#NAME?",
        0x24 => "#NUM!",
        0x2A => "#N/A",
        _ => "#FEHLER",
    };
}

/// <summary>Lesezeiger über Sätze, die über CONTINUE-Sätze weitergehen. Jeder neue Satz beginnt mit einem Kennbyte.</summary>
sealed class Lesen
{
    readonly byte[] b;
    readonly (int Von, int Bis)[] segmente;
    int s;
    int o;

    public Lesen(byte[] b, (int Von, int Bis)[] segmente, int ab)
    {
        this.b = b;
        this.segmente = segmente;
        o = segmente[0].Von + ab;
    }

    /// <summary>Springt über das Ende von Segmenten hinweg, bis o in einem Segment liegt.</summary>
    void Weiter()
    {
        while (s < segmente.Length && o >= segmente[s].Bis)
        {
            s++;
            if (s < segmente.Length) o = segmente[s].Von;
        }
    }

    /// <summary>Rohe n Bytes über Satzgrenzen hinweg, ohne Kennbytes. Nil, wenn die Sätze zu Ende sind.</summary>
    public byte[]? Roh(int n)
    {
        var aus = new List<byte>(n);
        while (aus.Count < n)
        {
            Weiter();
            if (s >= segmente.Length) return null;
            var k = Math.Min(n - aus.Count, segmente[s].Bis - o);
            for (var j = 0; j < k; j++) aus.Add(b[o + j]);
            o += k;
        }
        return aus.ToArray();
    }

    bool Ueberspringen(long n)
    {
        while (n > 0)
        {
            Weiter();
            if (s >= segmente.Length) return false;
            var k = (int)Math.Min(n, segmente[s].Bis - o);
            o += k;
            n -= k;
        }
        return true;
    }

    /// <summary>Zeichen: bei jedem neuen Satz steht ein Kennbyte davor (hoch = zwei Bytes je Zeichen).</summary>
    public string? Zeichen(int anzahl, bool hoch)
    {
        var text = new StringBuilder();
        var hb = hoch;
        var rest = anzahl;
        while (rest > 0)
        {
            if (s < segmente.Length && o >= segmente[s].Bis)
            {
                s++;
                if (s >= segmente.Length) return null;
                o = segmente[s].Von;
                if (o < segmente[s].Bis)
                {
                    hb = (b[o] & 1) != 0;
                    o++;
                }
                continue;
            }
            if (s >= segmente.Length) return null;
            var verfuegbar = segmente[s].Bis - o;
            if (hb)
            {
                var k = Math.Min(rest, verfuegbar / 2);
                // Ein angefangenes Zeichen am Satzende bleibt liegen und wird im nächsten Satz fertig gelesen.
                if (k == 0)
                {
                    o = segmente[s].Bis;
                    continue;
                }
                for (var j = 0; j < k; j++) text.Append((char)(b[o + 2 * j] | b[o + 2 * j + 1] << 8));
                o += 2 * k;
                rest -= k;
            }
            else
            {
                var k = Math.Min(rest, verfuegbar);
                for (var j = 0; j < k; j++) text.Append((char)b[o + j]);
                o += k;
                rest -= k;
            }
        }
        return text.ToString();
    }

    /// <summary>Ein Text mit Länge (2 Byte), Kennbyte, Zeichen und ggf. Schriftlängen und Erweiterungen.
    /// Reihenfolge nach dem Format: cch, Kennbyte, [cRun], [cbExtRst], Zeichen, dann 4*cRun Bytes Formatläufe, dann cbExtRst Bytes.</summary>
    public string? Text()
    {
        var c = Roh(2);
        var f = Roh(1);
        if (c is null || f is null) return null;
        var cch = c[0] | c[1] << 8;
        var kennbyte = f[0];
        var laeufe = 0;
        long erweiterung = 0;
        if ((kennbyte & 8) != 0)
        {
            var n = Roh(2);
            if (n is null) return null;
            laeufe = n[0] | n[1] << 8;
        }
        if ((kennbyte & 4) != 0)
        {
            var n = Roh(4);
            if (n is null) return null;
            erweiterung = BinaryPrimitives.ReadUInt32LittleEndian(n);
        }
        var t = Zeichen(cch, (kennbyte & 1) != 0);
        if (t is null || !Ueberspringen(4L * laeufe) || !Ueberspringen(erweiterung)) return null;
        return t;
    }
}
