using System.Buffers.Binary;
using System.Diagnostics;
using System.Text;
using static MehrliyWeb.Pruefer;

namespace MehrliyWeb;

/// <summary>Alte Excel- und PowerPoint-Dateien und OpenDocument. Dieselben Fälle wie XlsTests.swift und OdfPptTests.swift; alle Dateien entstehen hier.</summary>
static class AltesOfficeFaelle
{
    static void Pruefe(bool gut, string was) => Pruefer.Pruefe(gut, was);
    static byte[] U(string s) => Encoding.UTF8.GetBytes(s);
    static byte[] Cat(params byte[][] teile) => teile.SelectMany(t => t).ToArray();
    static byte[] L16(int v) => [(byte)v, (byte)(v >> 8)];
    static byte[] L32(long v) => [(byte)v, (byte)(v >> 8), (byte)(v >> 16), (byte)(v >> 24)];
    static byte[] Dbl(double d) { var b = new byte[8]; BinaryPrimitives.WriteDoubleLittleEndian(b, d); return b; }
    static byte[] Nul(int n) => new byte[n];

    /// <summary>Ein BIFF-Satz: Art, Länge, Daten.</summary>
    static byte[] Rec(int art, params byte[][] teile)
    {
        var d = Cat(teile);
        var k = new byte[4 + d.Length];
        BinaryPrimitives.WriteUInt16LittleEndian(k, (ushort)art);
        BinaryPrimitives.WriteUInt16LittleEndian(k.AsSpan(2), (ushort)d.Length);
        d.CopyTo(k, 4);
        return k;
    }

    /// <summary>Ein Kurztext mit zwei Längenbytes und Kennbyte 0 (ein Byte je Zeichen), so wie in der SST.</summary>
    static byte[] Kurz(string s) => Cat(L16(s.Length), new byte[] { 0 }, s.Select(c => (byte)c).ToArray());

    /// <summary>Ein Satz im PowerPoint-Format: Version, Instanz, Typ, Länge, Daten.</summary>
    static byte[] Atom(int typ, int ver, int inst, byte[] daten)
    {
        var k = new byte[8 + daten.Length];
        BinaryPrimitives.WriteUInt16LittleEndian(k, (ushort)(ver | inst << 4));
        BinaryPrimitives.WriteUInt16LittleEndian(k.AsSpan(2), (ushort)typ);
        BinaryPrimitives.WriteUInt32LittleEndian(k.AsSpan(4), (uint)daten.Length);
        daten.CopyTo(k, 8);
        return k;
    }

    /// <summary>Ein OLE2-Behälter (512 Byte je Sektor) mit den Strömen. Jeder Strom ist mindestens 4096 Byte groß, damit er im normalen Speicher liegt, nicht im Ministrom.</summary>
    static byte[] Behaelter(params (string Name, byte[] Daten)[] strome)
    {
        const int s = 512;
        var teile = new List<(string Name, byte[] Daten, int Start, int Sektoren)>();
        var zeiger = 0;
        foreach (var (name, daten) in strome)
        {
            var groesse = Math.Max(4096, daten.Length);
            var voll = new byte[groesse];
            daten.CopyTo(voll, 0);
            var n = (groesse + s - 1) / s;
            teile.Add((name, voll, zeiger, n));
            zeiger += n;
        }
        var verzeichnisStart = zeiger;
        var verzeichnisSektoren = (1 + teile.Count + 3) / 4;
        zeiger += verzeichnisSektoren;
        var fatStart = zeiger;
        var fat = 1;
        while (fat * 128 < zeiger + fat) fat++;
        var gesamt = zeiger + fat;

        var tabelle = new uint[fat * 128];
        Array.Fill(tabelle, 0xFFFFFFFFu);
        foreach (var t in teile)
            for (var k = 0; k < t.Sektoren; k++) tabelle[t.Start + k] = k < t.Sektoren - 1 ? (uint)(t.Start + k + 1) : 0xFFFFFFFEu;
        for (var k = 0; k < verzeichnisSektoren; k++) tabelle[verzeichnisStart + k] = k < verzeichnisSektoren - 1 ? (uint)(verzeichnisStart + k + 1) : 0xFFFFFFFEu;
        for (var k = 0; k < fat; k++) tabelle[fatStart + k] = 0xFFFFFFFDu;

        var datei = new byte[(gesamt + 1) * s];
        byte[] kopf = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
        kopf.CopyTo(datei, 0);
        BinaryPrimitives.WriteUInt16LittleEndian(datei.AsSpan(0x18), 0x3E);
        BinaryPrimitives.WriteUInt16LittleEndian(datei.AsSpan(0x1A), 3);
        BinaryPrimitives.WriteUInt16LittleEndian(datei.AsSpan(0x1C), 0xFFFE);
        BinaryPrimitives.WriteUInt16LittleEndian(datei.AsSpan(0x1E), 9);
        BinaryPrimitives.WriteUInt16LittleEndian(datei.AsSpan(0x20), 6);
        BinaryPrimitives.WriteUInt32LittleEndian(datei.AsSpan(0x2C), (uint)fat);
        BinaryPrimitives.WriteUInt32LittleEndian(datei.AsSpan(0x30), (uint)verzeichnisStart);
        BinaryPrimitives.WriteUInt32LittleEndian(datei.AsSpan(0x38), 4096);
        BinaryPrimitives.WriteUInt32LittleEndian(datei.AsSpan(0x3C), 0xFFFFFFFEu);
        BinaryPrimitives.WriteUInt32LittleEndian(datei.AsSpan(0x44), 0xFFFFFFFEu);
        for (var i = 0; i < 109; i++) BinaryPrimitives.WriteUInt32LittleEndian(datei.AsSpan(0x4C + 4 * i), i < fat ? (uint)(fatStart + i) : 0xFFFFFFFFu);

        // Verzeichnis: Wurzel, dann je ein Strom.
        var verz = new byte[verzeichnisSektoren * s];
        var eintraege = new List<(string Name, int Typ, int Start, int Groesse)> { ("Root Entry", 5, -2, 0) };
        foreach (var t in teile) eintraege.Add((t.Name, 2, t.Start, t.Daten.Length));
        for (var e = 0; e < eintraege.Count; e++)
        {
            var o = e * 128;
            var name = Encoding.Unicode.GetBytes(eintraege[e].Name);
            name.CopyTo(verz, o);
            BinaryPrimitives.WriteUInt16LittleEndian(verz.AsSpan(o + 64), (ushort)(name.Length + 2));
            verz[o + 66] = (byte)eintraege[e].Typ;
            verz[o + 67] = 1;
            for (var f = 68; f <= 76; f += 4) BinaryPrimitives.WriteUInt32LittleEndian(verz.AsSpan(o + f), 0xFFFFFFFFu);
            BinaryPrimitives.WriteUInt32LittleEndian(verz.AsSpan(o + 116), (uint)eintraege[e].Start);
            BinaryPrimitives.WriteUInt32LittleEndian(verz.AsSpan(o + 120), (uint)eintraege[e].Groesse);
        }
        verz.CopyTo(datei, (verzeichnisStart + 1) * s);
        foreach (var t in teile) t.Daten.CopyTo(datei, (t.Start + 1) * s);
        for (var k = 0; k < fat; k++)
            for (var j = 0; j < 128; j++) BinaryPrimitives.WriteUInt32LittleEndian(datei.AsSpan((fatStart + k + 1) * s + 4 * j), tabelle[k * 128 + j]);
        return datei;
    }

    static Datei.Fehler FehlerVon<T>(Func<T> f)
    {
        try { f(); return Datei.Fehler.Keiner; }
        catch (OfficeFehler e) { return e.Art; }
    }

    // Excel (BIFF8)

    static byte[] Xf(int ifmt) => Rec(0x00E0, L16(0), L16(ifmt), Nul(16));

    /// <summary>Die Mappe: Globalteil mit SST und Blatt-Köpfen, dann die Blätter. Die Lagen der Blätter werden zweimal berechnet.</summary>
    static byte[] Mappe(string[] sst, (string Name, int Zustand)[] blaetter, byte[][] inhalte, byte[]? zusatz = null)
    {
        byte[] Globalteil(int[] lagen)
        {
            var kopfe = Cat(blaetter.Select((b, i) => Rec(0x0085, L32(lagen[i]), new byte[] { (byte)b.Zustand, 0 }, new byte[] { (byte)b.Name.Length, 0 }, U(b.Name))).ToArray());
            var s = Cat(sst.Select(Kurz).ToArray());
            var sstSatz = Rec(0x00FC, L32(sst.Length), L32(sst.Length), s);
            return Cat(Rec(0x0809, L16(0x0600), L16(0x0005), L16(0), L16(0)), zusatz ?? Array.Empty<byte>(), Xf(0), Xf(14), Xf(0), sstSatz, kopfe, Rec(0x000A));
        }
        var grob = Globalteil(new int[blaetter.Length]);
        var lagen = new int[blaetter.Length];
        var o = grob.Length;
        for (var i = 0; i < blaetter.Length; i++) { lagen[i] = o; o += inhalte[i].Length; }
        return Cat(new[] { Globalteil(lagen) }.Concat(inhalte).ToArray());
    }

    static byte[] Blatt(params byte[][] zellen) => Cat(Rec(0x0809, L16(0x0600), L16(0x0010), L16(0), L16(0)), Cat(zellen), Rec(0x000A));
    static byte[] Text(int r, int c, int idx) => Rec(0x00FD, L16(r), L16(c), L16(0), L32(idx));
    static byte[] Zahl(int r, int c, int xf, double d) => Rec(0x0203, L16(r), L16(c), L16(xf), Dbl(d));
    static byte[] Rk(int r, int c, int xf, uint rk) => Rec(0x027E, L16(r), L16(c), L16(xf), L32(rk));
    static byte[] Wahr(int r, int c, int wert, int fehler) => Rec(0x0205, L16(r), L16(c), L16(0), new byte[] { (byte)wert, (byte)fehler });
    /// <summary>Formel, deren Ergebnis im nächsten STRING-Satz steht.</summary>
    static byte[] FormelText(int r, int c) => Rec(0x0006, L16(r), L16(c), L16(0), new byte[] { 0, 0, 0, 0, 0, 0, 0xFF, 0xFF }, L16(0));
    static byte[] FormelFehler(int r, int c, int code) => Rec(0x0006, L16(r), L16(c), L16(0), new byte[] { 2, 0, (byte)code, 0, 0, 0, 0xFF, 0xFF }, L16(0));
    static byte[] FormelWert(string s) => Rec(0x0207, Kurz(s));

    static byte[] ZweiBlaetter() => Mappe(
        ["Name", "Wert", "geheim"],
        [("Daten", 0), ("Versteckt", 1)],
        [
            Blatt(Text(0, 0, 0), Text(0, 1, 1), Zahl(1, 0, 1, 45658), Zahl(1, 1, 0, 1.5), Wahr(2, 0, 1, 0), Rk(2, 1, 0, (7 << 2) | 2), FormelText(3, 0), FormelWert("Formel"), FormelFehler(3, 1, 0x07)),
            Blatt(Text(0, 0, 2)),
        ]);

    static string ZweiBlaetterSoll() =>
        "## Daten\n\n| Name | Wert |\n| --- | --- |\n| 2025-01-01 | 1.5 |\n| " + T("WAHR", "TRUE") + " | 7 |\n| Formel | #DIV/0! |\n\n## Versteckt" + T(" (ausgeblendet)", " (hidden)") + "\n\n| geheim |\n| --- |";

    // PowerPoint (PPT)

    static byte[] Praesentation(bool mitFolien, bool verschluesselt = false, uint? edit = null)
    {
        var folie = Atom(0x03EE, 0xF, 0, Cat(Atom(0x03EF, 2, 0, Cat(Nul(16), L32(77), Nul(4))), Atom(0x0FA0, 0, 0, Encoding.Unicode.GetBytes("Erste Folie"))));
        var notiz = Atom(0x03F0, 0xF, 0, Atom(0x0FA8, 0, 0, Encoding.Latin1.GetBytes("Sprechernotiz")));
        var listeFolien = Atom(0x0FF0, 0xF, 0, Atom(0x03F3, 0, 0, Cat(L32(2), Nul(16))));
        var listeNotiz = Atom(0x0FF0, 0xF, 2, Atom(0x03F3, 0, 0, Cat(L32(3), L32(0), L32(0), L32(77))));
        var dokument = Atom(0x03E8, 0xF, 0, mitFolien ? Cat(listeFolien, listeNotiz) : Nul(0));
        var folieOff = 0;
        var notizOff = folie.Length;
        var dokOff = notizOff + notiz.Length;
        var verzOff = dokOff + dokument.Length;
        var verz = mitFolien
            ? Atom(0x1772, 0, 0, Cat(L32((3 << 20) | 1), L32(dokOff), L32(folieOff), L32(notizOff)))
            : Atom(0x1772, 0, 0, Cat(L32((1 << 20) | 1), L32(dokOff)));
        var editOff = verzOff + verz.Length;
        var editAtom = Atom(0x0FF5, 0, 0, Cat(L32(0), L32(0), L32(0), L32(verzOff), L32(1), L32(3), Nul(8)));
        var strom = Cat(folie, notiz, dokument, verz, editAtom);
        var benutzer = new byte[4096];
        L32(edit ?? (uint)editOff).CopyTo(benutzer, 16);
        return verschluesselt
            ? Behaelter(("PowerPoint Document", strom), ("Current User", benutzer), ("EncryptedSummary", Nul(10)))
            : Behaelter(("PowerPoint Document", strom), ("Current User", benutzer));
    }

    static string PraesentationSoll() => "## " + T("Folie ", "Slide ") + "1\n\n" + T("Erste Folie", "Erste Folie") + "\n\n" + T("Notizen: ", "Notes: ") + "Sprechernotiz";

    // OpenDocument

    internal const string ODF_KOPF = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\" xmlns:presentation=\"urn:oasis:names:tc:opendocument:xmlns:presentation:1.0\">";

    static byte[] Odf(string art, string inhalt, bool verschluesselt = false)
    {
        var teile = new List<OfficeFaelle.Teil> { OfficeFaelle.Roh("mimetype", U("application/vnd.oasis.opendocument." + art)), OfficeFaelle.Klein("content.xml", ODF_KOPF + inhalt + "</office:document-content>") };
        if (verschluesselt) teile.Add(OfficeFaelle.Klein("META-INF/manifest.xml", "<manifest><file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"><encryption-data/></file-entry></manifest>"));
        return OfficeFaelle.MachZip([.. teile]);
    }

    static string OdfText(byte[] d) => Office.Markdown(d).Text;

    const string ODT_INHALT = "<office:body><office:text><text:h text:outline-level=\"1\">Titel</text:h><text:p>Absatz <text:span>mit</text:span><text:s text:c=\"2\"/>Text<text:note text:note-class=\"footnote\"><text:note-body><text:p>Fußnote eins</text:p></text:note-body></text:note></text:p><text:list><text:list-item><text:p>Punkt A</text:p></text:list-item></text:list><table:table table:name=\"T\"><table:table-row><table:table-cell><text:p>a</text:p></table:table-cell><table:table-cell><text:p>b|c</text:p></table:table-cell></table:table-row></table:table></office:text></office:body>";
    const string ODS_INHALT = "<office:body><office:spreadsheet><table:table table:name=\"Daten\"><table:table-row><table:table-cell office:value-type=\"float\" office:value=\"42\"/><table:table-cell office:value-type=\"string\"><text:p>Text</text:p></table:table-cell></table:table-row></table:table><table:table table:name=\"Versteckt\" table:display=\"false\"><table:table-row><table:table-cell><text:p>geheim</text:p></table:table-cell></table:table-row></table:table></office:spreadsheet></office:body>";
    const string ODP_INHALT = "<office:body><office:presentation><draw:page draw:name=\"page1\"><draw:frame><draw:text-box><text:p>Folientext</text:p></draw:text-box></draw:frame><presentation:notes><draw:frame><draw:text-box><text:p>Notiz</text:p></draw:text-box></draw:frame></presentation:notes></draw:page></office:presentation></office:body>";

    /// <summary>Gültiges Muster je Art, wie es im Dateiangriff und im Programm geprüft wird.</summary>
    public static byte[] Beispiel(string art) => art switch
    {
        "xls" => Behaelter(("Workbook", ZweiBlaetter())),
        "ppt" => Praesentation(true),
        "odt" => Odf("text", ODT_INHALT),
        "ods" => Odf("spreadsheet", ODS_INHALT),
        "odp" => Odf("presentation", ODP_INHALT),
        _ => throw new ArgumentException(art),
    };

    public static void Alle()
    {
        // Excel
        var biff = ZweiBlaetter();
        var mappe = Behaelter(("Workbook", biff));
        var text = Xls.Markdown(mappe);
        Pruefe(text == ZweiBlaetterSoll(), $"Excel: Blätter und Zellen «{text?.ReplaceLineEndings("⏎")}»");
        Pruefe(Xls.Markdown(Behaelter(("Dummy", Nul(10)))) is null, "Excel: ohne Arbeitsmappe ist es keine Tabelle");
        Gleich(FehlerVon(() => Xls.Markdown(Behaelter(("Book", biff)))), Datei.Fehler.AltesXls, "Excel 5 (Book)");
        Gleich(FehlerVon(() => Xls.Markdown(Behaelter(("Workbook", Mappe(["Name"], [("A", 0)], [Blatt(Text(0, 0, 0))], Rec(0x002F, L16(0), Nul(4))))))), Datei.Fehler.Passwort, "Excel mit Passwort");
        var zeilen = Cat(Enumerable.Range(0, 5001).Select(r => Zahl(r, 0, 0, r)).ToArray());
        var gross = Xls.Markdown(Behaelter(("Workbook", Mappe(["Name"], [("Lang", 0)], [Blatt(zeilen)]))))!;
        Pruefe(gross.Contains("(gekürzt)", StringComparison.Ordinal) && gross.Split('\n').Count(z => z.StartsWith('|')) == 5001, "Excel: Grenze von 5000 Zeilen");
        // Kaputt: Die SST kündigt fünf Einträge an, es gibt zwei. Das ist beschädigt, nicht still leer.
        Gleich(FehlerVon(() => Xls.Markdown(Behaelter(("Workbook", Cat(Rec(0x0809, L16(0x0600), L16(0x0005), L16(0), L16(0)), Rec(0x00FC, L32(2), L32(5), Kurz("a"), Kurz("b")), Rec(0x000A)))))), Datei.Fehler.Beschaedigt, "Excel: SST mit fehlenden Einträgen");

        // PowerPoint
        Pruefe(Ppt.Markdown(Praesentation(true)) == PraesentationSoll(), $"PowerPoint: Folie mit Notiz «{Ppt.Markdown(Praesentation(true))?.ReplaceLineEndings("⏎")}»");
        Pruefe(Ppt.Markdown(Praesentation(false)) == T("Die Präsentation hat keine Folien.", "The presentation has no slides."), "PowerPoint: ohne Folienliste");
        Gleich(FehlerVon(() => Ppt.Markdown(Praesentation(true, verschluesselt: true))), Datei.Fehler.Passwort, "PowerPoint mit Passwort");
        Gleich(FehlerVon(() => Ppt.Markdown(Praesentation(true, edit: 0x7FFF0000))), Datei.Fehler.Beschaedigt, "PowerPoint: Zeiger hinter dem Ende");
        Pruefe(Ppt.Markdown(Behaelter(("Dummy", Nul(10)))) is null, "PowerPoint: ohne Strom ist es keine Präsentation");

        // Der Käfig fängt jeden Fehler, aber keine Schleife darf ewig laufen (wie bei den alten Word-Dateien).
        var zufall = new Random(1);
        var uhr = Stopwatch.StartNew();
        foreach (var (name, ganz) in new[] { ("xls", mappe), ("ppt", Praesentation(true)) })
        {
            uhr.Restart();
            for (var n = 0; n < 1500; n++)
            {
                var k = (byte[])ganz.Clone();
                for (var i = zufall.Next(1, 6); i > 0; i--) k[zufall.Next(k.Length)] = (byte)zufall.Next(256);
                try { if (name == "xls") Xls.Markdown(k); else Ppt.Markdown(k); } catch (Exception) { }
            }
            Pruefe(uhr.ElapsedMilliseconds < 20_000, $"{name}: 1500 kaputte Dateien dauern {uhr.ElapsedMilliseconds} ms");
        }

        // OpenDocument
        var odt = OdfText(Odf("text", ODT_INHALT));
        Pruefe(odt.Contains("# Titel", StringComparison.Ordinal) && odt.Contains("Absatz mit  Text", StringComparison.Ordinal) && odt.Contains("- Punkt A", StringComparison.Ordinal)
            && odt.Contains("| a | b/c |", StringComparison.Ordinal) && odt.Contains("## " + T("Fußnoten", "Footnotes") + "\n\n1. Fußnote eins", StringComparison.Ordinal), $"OpenDocument Text «{odt.ReplaceLineEndings("⏎")}»");
        var ods = OdfText(Odf("spreadsheet", ODS_INHALT));
        Pruefe(ods == "## Daten\n\n| 42 | Text |\n| --- | --- |\n\n## Versteckt" + T(" (ausgeblendet)", " (hidden)") + "\n\n| geheim |\n| --- |", $"OpenDocument Tabelle «{ods.ReplaceLineEndings("⏎")}»");
        var odp = OdfText(Odf("presentation", ODP_INHALT));
        Pruefe(odp == "## " + T("Folie ", "Slide ") + "1\n\nFolientext\n\n" + T("Notizen: ", "Notes: ") + "Notiz", $"OpenDocument Präsentation «{odp.ReplaceLineEndings("⏎")}»");
        Gleich(FehlerVon(() => Office.Markdown(Odf("text", "<office:body/>", verschluesselt: true))), Datei.Fehler.Passwort, "OpenDocument mit Passwort");
        Gleich(FehlerVon(() => Office.Markdown(Odf("chart", "<office:body/>"))), Datei.Fehler.Unbekannt, "OpenDocument unbekannter Art");
    }
}
