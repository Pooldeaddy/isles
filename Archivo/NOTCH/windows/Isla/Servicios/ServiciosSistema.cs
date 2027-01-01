// Batería, temporizador/Pomodoro, portapapeles y bandeja de archivos.
using System;
using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Isla.Nucleo;
using Windows.System.Power;

namespace Isla.Servicios;

// ───────────────────────────── Batería ─────────────────────────────

public sealed class ServicioBateria : Observable
{
    private readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    private int nivel = 100;
    private bool conectado, cargando, tieneBateria;

    public int Nivel { get => nivel; private set => Asignar(ref nivel, value); }
    public bool Conectado { get => conectado; private set => Asignar(ref conectado, value); }
    public bool Cargando { get => cargando; private set => Asignar(ref cargando, value); }
    public bool TieneBateria { get => tieneBateria; private set => Asignar(ref tieneBateria, value); }
    public string Texto => $"{Nivel} %";

    public event Action<bool, int>? ConexionCambiada;
    public event Action<int>? Baja;
    public event Action? Completa;

    public ServicioBateria()
    {
        Leer(primera: true);
        PowerManager.RemainingChargePercentChanged += (_, _) => ui.InvokeAsync(() => Leer());
        PowerManager.PowerSupplyStatusChanged += (_, _) => ui.InvokeAsync(() => Leer());
        PowerManager.BatteryStatusChanged += (_, _) => ui.InvokeAsync(() => Leer());
    }

    private void Leer(bool primera = false)
    {
        var nuevoNivel = PowerManager.RemainingChargePercent;
        var nuevoConectado = PowerManager.PowerSupplyStatus != PowerSupplyStatus.NotPresent;
        TieneBateria = PowerManager.BatteryStatus != BatteryStatus.NotPresent;
        if (!primera && TieneBateria)
        {
            if (nuevoConectado != Conectado) ConexionCambiada?.Invoke(nuevoConectado, nuevoNivel);
            if (!nuevoConectado && nuevoNivel < Nivel && nuevoNivel is 20 or 10 or 5) Baja?.Invoke(nuevoNivel);
            if (nuevoConectado && nuevoNivel == 100 && Nivel < 100) Completa?.Invoke();
        }
        Nivel = nuevoNivel;
        Conectado = nuevoConectado;
        Cargando = PowerManager.BatteryStatus == BatteryStatus.Charging;
        Avisar(nameof(Texto));
    }
}

// ─────────────────────── Temporizador / Pomodoro ───────────────────────

public enum ModoTemporizador { Libre, PomodoroTrabajo, PomodoroDescanso }

public sealed class ServicioTemporizador : Observable
{
    private readonly DispatcherTimer reloj = new() { Interval = TimeSpan.FromMilliseconds(250) };
    private DateTime? fin;
    private TimeSpan? restanteEnPausa;
    private TimeSpan duracion;
    private ModoTemporizador modo;
    private int pomodoros;

    public ModoTemporizador Modo { get => modo; private set => Asignar(ref modo, value); }
    public int PomodorosCompletados { get => pomodoros; private set => Asignar(ref pomodoros, value); }
    public bool Activo => fin is not null || restanteEnPausa is not null;
    public bool EnPausa => restanteEnPausa is not null;
    public TimeSpan Restante => restanteEnPausa ?? (fin is { } f ? (f - DateTime.Now < TimeSpan.Zero ? TimeSpan.Zero : f - DateTime.Now) : TimeSpan.Zero);
    public double FraccionRestante => duracion.TotalSeconds > 0 ? Restante.TotalSeconds / duracion.TotalSeconds : 0;
    public string Texto => Activo ? Formato.Duracion(Restante.TotalSeconds) : "0:00";
    public string Etiqueta => EnPausa ? "En pausa" : Modo switch
    {
        ModoTemporizador.PomodoroTrabajo => "Concentración",
        ModoTemporizador.PomodoroDescanso => "Descanso",
        _ => "Temporizador"
    };

    public event Action<ModoTemporizador>? Terminado;

    public ServicioTemporizador() => reloj.Tick += (_, _) => Comprobar();

    public void Iniciar(double minutos, ModoTemporizador nuevo = ModoTemporizador.Libre)
    {
        Modo = nuevo;
        duracion = TimeSpan.FromMinutes(minutos);
        restanteEnPausa = null;
        fin = DateTime.Now + duracion;
        reloj.Start();
        Refrescar();
    }

    public void IniciarPomodoro() => Iniciar(25, ModoTemporizador.PomodoroTrabajo);

    public void Sumar(double minutos)
    {
        var extra = TimeSpan.FromMinutes(minutos);
        if (restanteEnPausa is { } r) restanteEnPausa = r + extra;
        else if (fin is { } f) fin = f + extra;
        duracion += extra;
        Refrescar();
    }

    public void AlternarPausa()
    {
        if (restanteEnPausa is { } r) { fin = DateTime.Now + r; restanteEnPausa = null; reloj.Start(); }
        else if (fin is not null) { restanteEnPausa = Restante; fin = null; reloj.Stop(); }
        Refrescar();
    }

    public void Detener()
    {
        fin = null; restanteEnPausa = null; reloj.Stop();
        Refrescar();
    }

    private void Comprobar()
    {
        Refrescar();
        if (fin is not { } f || f > DateTime.Now) return;
        var terminado = Modo;
        Detener();
        if (terminado == ModoTemporizador.PomodoroTrabajo)
        {
            PomodorosCompletados++;
            Iniciar(5, ModoTemporizador.PomodoroDescanso);
        }
        Terminado?.Invoke(terminado);
    }

    private void Refrescar() =>
        Avisar(nameof(Activo), nameof(EnPausa), nameof(Restante), nameof(FraccionRestante), nameof(Texto), nameof(Etiqueta));
}

// ───────────────────────────── Portapapeles ─────────────────────────────

public sealed class ServicioPortapapeles : Observable
{
    private const int WM_CLIPBOARDUPDATE = 0x031D;
    private const int Maximo = 15;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool AddClipboardFormatListener(IntPtr hwnd);

    public ObservableCollection<string> Elementos { get; } = [];
    public bool Vacio => Elementos.Count == 0;
    private string? ultimoPropio;

    public ServicioPortapapeles() => Elementos.CollectionChanged += (_, _) => Avisar(nameof(Vacio));

    /// Se engancha a la ventana para recibir WM_CLIPBOARDUPDATE (sin sondeo).
    public void Conectar(Window ventana)
    {
        var hwnd = new WindowInteropHelper(ventana).Handle;
        AddClipboardFormatListener(hwnd);
        HwndSource.FromHwnd(hwnd)?.AddHook((IntPtr h, int msg, IntPtr w, IntPtr l, ref bool manejado) =>
        {
            if (msg == WM_CLIPBOARDUPDATE) Revisar();
            return IntPtr.Zero;
        });
    }

    private void Revisar()
    {
        if (!Ajustes.Actual.HistorialPortapapeles) return;
        try
        {
            var datos = Clipboard.GetDataObject();
            // Convención de Windows para que los gestores de contraseñas excluyan su contenido.
            if (datos is null
                || datos.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing")
                || datos.GetDataPresent("Clipboard Viewer Ignore")
                || !Clipboard.ContainsText()) return;
            var texto = Clipboard.GetText().Trim();
            if (texto.Length == 0 || texto == ultimoPropio) return;
            Elementos.Remove(texto);
            Elementos.Insert(0, texto);
            while (Elementos.Count > Maximo) Elementos.RemoveAt(Elementos.Count - 1);
        }
        catch (COMException) { /* otra app tiene el portapapeles bloqueado */ }
    }

    public void Copiar(string texto)
    {
        ultimoPropio = texto;
        try { Clipboard.SetText(texto); } catch (COMException) { }
        Elementos.Remove(texto);
        Elementos.Insert(0, texto);
    }
}

// ───────────────────────────── Bandeja ─────────────────────────────

public sealed class ArchivoBandeja
{
    public required string Ruta { get; init; }
    public string Nombre => Path.GetFileName(Ruta.TrimEnd('\\'));
    public ImageSource? Icono { get; init; }
}

public sealed class BandejaArchivos : Observable
{
    public ObservableCollection<ArchivoBandeja> Archivos { get; } = [];
    public bool Vacia => Archivos.Count == 0;
    public string Resumen => Archivos.Count == 1 ? "1 archivo" : $"{Archivos.Count} archivos";

    public BandejaArchivos() => Archivos.CollectionChanged += (_, _) => Avisar(nameof(Vacia), nameof(Resumen));

    public void Anadir(string[] rutas)
    {
        foreach (var ruta in rutas.Where(r => Archivos.All(a => a.Ruta != r)))
            Archivos.Add(new ArchivoBandeja { Ruta = ruta, Icono = IconoDe(ruta) });
    }

    public void Quitar(ArchivoBandeja a) => Archivos.Remove(a);
    public void Vaciar() => Archivos.Clear();

    public static void Abrir(ArchivoBandeja a) =>
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(a.Ruta) { UseShellExecute = true });

    public static void MostrarEnExplorador(ArchivoBandeja a) =>
        System.Diagnostics.Process.Start("explorer.exe", $"/select,\"{a.Ruta}\"");

    private static ImageSource? IconoDe(string ruta)
    {
        try
        {
            if (Directory.Exists(ruta)) return null;
            using var icono = System.Drawing.Icon.ExtractAssociatedIcon(ruta);
            if (icono is null) return null;
            var imagen = Imaging.CreateBitmapSourceFromHIcon(icono.Handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
            imagen.Freeze();
            return imagen;
        }
        catch { return null; }
    }
}
