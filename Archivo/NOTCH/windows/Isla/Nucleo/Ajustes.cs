// Ajustes persistentes en %AppData%\Isla\ajustes.json.
using System;
using System.IO;
using System.Text.Json;
using Microsoft.Win32;

namespace Isla.Nucleo;

public sealed class Ajustes
{
    public bool OcultarEnReposo { get; set; } = false;
    /// Distancia al borde superior de la pantalla (0–80).
    public double SeparacionBorde { get; set; } = 4;
    /// -1 izquierda … 0 centro … 1 derecha.
    public double PosicionHorizontal { get; set; } = 0;
    public bool SeguirCursor { get; set; } = true;
    public bool MostrarAgentes { get; set; } = true;
    public bool AvisosAgentes { get; set; } = true;
    public bool SonidoAgentes { get; set; } = true;
    public bool ExpandirAlPasar { get; set; } = true;
    public int RetardoExpansionMs { get; set; } = 150;
    public bool MostrarMultimedia { get; set; } = true;
    public bool AvisoCancion { get; set; } = true;
    public bool MostrarCalendario { get; set; } = true;
    public int MinutosAvisoEvento { get; set; } = 10;
    public bool AvisosBateria { get; set; } = true;
    public bool HistorialPortapapeles { get; set; } = false;

    public static string Carpeta { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Isla");
    private static string Archivo => Path.Combine(Carpeta, "ajustes.json");

    public static Ajustes Actual { get; private set; } = Cargar();

    /// Se lanza al mover los controles de posición, para verlo al momento.
    public static event Action? PosicionCambiada;
    public static void AvisarPosicion() => PosicionCambiada?.Invoke();

    private static Ajustes Cargar()
    {
        try
        {
            if (File.Exists(Archivo))
                return JsonSerializer.Deserialize<Ajustes>(File.ReadAllText(Archivo)) ?? new Ajustes();
        }
        catch { /* archivo corrupto: valores por defecto */ }
        return new Ajustes();
    }

    public void Guardar()
    {
        Directory.CreateDirectory(Carpeta);
        File.WriteAllText(Archivo, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
    }

    // Inicio con Windows mediante la clave Run del usuario.
    private const string ClaveRun = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public static bool IniciarConWindows
    {
        get
        {
            using var clave = Registry.CurrentUser.OpenSubKey(ClaveRun);
            return clave?.GetValue("Isla") is not null;
        }
        set
        {
            using var clave = Registry.CurrentUser.OpenSubKey(ClaveRun, writable: true);
            if (clave is null) return;
            if (value) clave.SetValue("Isla", $"\"{Environment.ProcessPath}\"");
            else clave.DeleteValue("Isla", throwOnMissingValue: false);
        }
    }
}
