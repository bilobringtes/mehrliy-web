using System.Text;
using MehrliyWeb;

if (args is [Datei.Schalter]) { await Datei.ImKaefig(); return 0; }
if (args is [Datei.ErkenneSchalter]) { await Datei.ErkenneImKaefig(); return 0; }
if (args is ["mcp"]) { await Mcp.Starte(); await Browser.Aufgeraeumt(); return 0; }

Console.OutputEncoding = new UTF8Encoding(false);
// website [--max=N] [--ohne-links] [--suche=Wörter] Adresse: ganze Website lesen, nur auf diesem PC.
if (args is ["website", ..])
{
    var grenze = Website.Grenze(args.FirstOrDefault(a => a.StartsWith("--max=", StringComparison.Ordinal))?[6..]);
    var erlaubt = args.Skip(1).All(a => a is "--ohne-links" || a.StartsWith("--max=", StringComparison.Ordinal) || a.StartsWith("--suche=", StringComparison.Ordinal) || !a.StartsWith("--", StringComparison.Ordinal));
    var ziele = args.Skip(1).Where(a => !a.StartsWith("--", StringComparison.Ordinal)).ToList();
    if (grenze is not { } grenzeWert || !erlaubt || ziele.Count != 1)
    {
        Console.WriteLine(T("Aufruf: mehrliy-web website [--max=N] [--ohne-links] [--suche=Wörter] Adresse", "Usage: mehrliy-web website [--max=N] [--ohne-links] [--suche=words] address"));
        return 2;
    }
    var suchwoerter = args.FirstOrDefault(a => a.StartsWith("--suche=", StringComparison.Ordinal))?[8..] ?? "";
    var bericht = await Website.Lies(ziele[0], grenzeWert, suchwoerter, !args.Contains("--ohne-links"), text => Console.WriteLine(text + "\n"), ende: CancellationToken.None);
    Console.WriteLine(bericht.Text());
    await Browser.Aufgeraeumt();
    return bericht.Ok ? 0 : 1;
}
// foto Adresse: Bildschirmfoto der ganzen Seite als PNG in „Downloads\Mehrliy Web“. Nur für Webseiten.
if (args is ["foto", ..])
{
    if (args is not ["foto", var ziel] || ziel.StartsWith("--", StringComparison.Ordinal))
    {
        Console.WriteLine(T("Aufruf: mehrliy-web foto Adresse", "Usage: mehrliy-web foto address"));
        return 2;
    }
    var (fotoOk, fotoText) = await Foto.Mache(ziel);
    Console.WriteLine(fotoText + "\n");
    await Browser.Aufgeraeumt();
    return fotoOk ? 0 : 1;
}
var adressen = args.Where(a => !a.StartsWith("--", StringComparison.Ordinal)).ToList();
var suche = args.FirstOrDefault(a => a.StartsWith("--suche=", StringComparison.Ordinal))?[8..] ?? "";
if (adressen.Count == 0 || args.Any(a => a.StartsWith("--", StringComparison.Ordinal) && a is not ("--ohne-links" or "--laden" or "--neu") && !a.StartsWith("--suche=", StringComparison.Ordinal))
    || (args.Contains("--neu") && args.Contains("--laden")))
{
    Console.WriteLine(T("""
        Aufruf: mehrliy-web [--ohne-links] [--neu] [--suche=Wörter] Adresse [Adresse …]
                mehrliy-web --laden Adresse [Adresse …]
                mehrliy-web website [--max=N] [--ohne-links] [--suche=Wörter] Adresse
                mehrliy-web foto Adresse
        mehrliy-web mcp
        Öffnet öffentliche Webseiten unsichtbar und gibt ihren Text als Markdown aus. Rückgabewert 1, wenn eine Seite nicht lesbar war.
        Liest auch PDF, Word, Excel, PowerPoint und Text in Bildern. `--suche` zeigt nur passende Abschnitte.
        `--laden` legt Dateien in „Downloads\Mehrliy Web“ ab, ohne sie zu öffnen.
        `--neu` merkt den Text je Adresse (nur auf diesem PC) und zeigt beim nächsten Lesen nur die Änderungen.
        `foto` macht ein Bildschirmfoto der ganzen Seite als PNG in „Downloads\Mehrliy Web“ und nennt den Pfad.
        Mit `mcp` ist es ein Werkzeug für KI-Programme (Model Context Protocol über Ein- und Ausgabe).
        """, """
        Usage: mehrliy-web [--ohne-links] [--neu] [--suche=words] address [address …]
               mehrliy-web --laden address [address …]
               mehrliy-web website [--max=N] [--ohne-links] [--suche=words] address
               mehrliy-web foto address
               mehrliy-web mcp
        Opens public web pages invisibly and prints their text as Markdown. Exit code 1 if a page could not be read.
        Also reads PDF, Word, Excel, PowerPoint and text in images. `--ohne-links` leaves out links, `--suche` shows only matching passages.
        `--laden` saves files in “Downloads\Mehrliy Web” without opening them.
        `--neu` remembers the text per address (on this PC only) and shows only the changes next time.
        `foto` takes a screenshot of the whole page as PNG in “Downloads\Mehrliy Web” and names the path.
        With `mcp` it is a tool for AI programs (Model Context Protocol over standard input and output).
        """));
    return args is ["--hilfe"] or ["--help"] ? 0 : 2;
}
List<(string Text, bool Gut)> ergebnisse = [];
if (args.Contains("--laden")) foreach (var a in adressen) ergebnisse.Add(await Ausgabe.Lade(a));
else ergebnisse = await Ausgabe.Lies(adressen, !args.Contains("--ohne-links"), suche, neu: args.Contains("--neu"));
foreach (var e in ergebnisse) Console.WriteLine(e.Text + "\n");
await Browser.Aufgeraeumt();
return ergebnisse.All(e => e.Gut) ? 0 : 1;
