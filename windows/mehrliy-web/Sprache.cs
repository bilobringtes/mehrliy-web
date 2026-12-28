global using static MehrliyWeb.Sprache;
using System.Runtime.InteropServices;

namespace MehrliyWeb;

/// <summary>Meldungen auf Deutsch, wenn Windows deutsch eingestellt ist, sonst auf Englisch. MEHRLIY_WEB_LANG=de oder en legt es fest.</summary>
static class Sprache
{
    static readonly bool deutsch = Environment.GetEnvironmentVariable("MEHRLIY_WEB_LANG") is { Length: > 0 } wahl
        ? wahl.StartsWith("de", StringComparison.OrdinalIgnoreCase) : (GetUserDefaultUILanguage() & 0x3ff) == 7;

    /// <summary>Für den Käfig, der dieselbe Sprache sprechen soll.</summary>
    public static string Kuerzel => T("de", "en");

    public static string T(string de, string en) => deutsch ? de : en;

    [DllImport("kernel32.dll")] static extern ushort GetUserDefaultUILanguage();
}
