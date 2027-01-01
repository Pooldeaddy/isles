// «En reproducción» con la API oficial de Windows (System Media Transport Controls):
// funciona con Spotify, navegadores, Música/Reproductor multimedia, VLC, etc.
using System;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Isla.Nucleo;
using Windows.Media.Control;

namespace Isla.Servicios;

public sealed class ServicioMultimedia : Observable
{
    private readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    private GlobalSystemMediaTransportControlsSessionManager? gestor;
    private GlobalSystemMediaTransportControlsSession? sesion;
    private readonly DispatcherTimer reloj;

    private string titulo = "", artista = "", aplicacion = "";
    private bool reproduciendo, hayPista;
    private ImageSource? caratula;
    private double duracion, posicionBase;
    private DateTimeOffset fechaBase = DateTimeOffset.Now;

    public string Titulo { get => titulo; private set => Asignar(ref titulo, value); }
    public string Artista { get => artista; private set => Asignar(ref artista, value); }
    public string Aplicacion { get => aplicacion; private set => Asignar(ref aplicacion, value); }
    public bool Reproduciendo { get => reproduciendo; private set => Asignar(ref reproduciendo, value); }
    public bool HayPista { get => hayPista; private set => Asignar(ref hayPista, value); }
    public ImageSource? Caratula { get => caratula; private set => Asignar(ref caratula, value); }
    public double Duracion { get => duracion; private set => Asignar(ref duracion, value); }

    public double Posicion
    {
        get
        {
            var p = Reproduciendo ? posicionBase + (DateTimeOffset.Now - fechaBase).TotalSeconds : posicionBase;
            return Math.Clamp(p, 0, Math.Max(Duracion, 0));
        }
    }

    public double Progreso => Duracion > 0 ? Posicion / Duracion : 0;
    public string TextoPosicion => Formato.Duracion(Posicion);
    public string TextoRestante => "-" + Formato.Duracion(Duracion - Posicion);

    /// Se lanza cuando empieza a sonar una canción distinta.
    public event Action? PistaCambiada;

    public ServicioMultimedia()
    {
        reloj = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        reloj.Tick += (_, _) => Avisar(nameof(Posicion), nameof(Progreso), nameof(TextoPosicion), nameof(TextoRestante));
        reloj.Start();
    }

    public async Task IniciarAsync()
    {
        try
        {
            gestor = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
            gestor.CurrentSessionChanged += (_, _) => ui.InvokeAsync(CambiarSesion);
            CambiarSesion();
        }
        catch
        {
            HayPista = false; // Windows sin SMTC (muy antiguo o N sin Media Feature Pack)
        }
    }

    private void CambiarSesion()
    {
        if (sesion is not null)
        {
            sesion.MediaPropertiesChanged -= AlCambiarPropiedades;
            sesion.PlaybackInfoChanged -= AlCambiarReproduccion;
            sesion.TimelinePropertiesChanged -= AlCambiarLinea;
        }
        sesion = gestor?.GetCurrentSession();
        if (sesion is null)
        {
            HayPista = false; Reproduciendo = false; Caratula = null;
            return;
        }
        sesion.MediaPropertiesChanged += AlCambiarPropiedades;
        sesion.PlaybackInfoChanged += AlCambiarReproduccion;
        sesion.TimelinePropertiesChanged += AlCambiarLinea;
        Aplicacion = NombreAplicacion(sesion.SourceAppUserModelId);
        LeerReproduccion();
        LeerLinea();
        _ = LeerPropiedadesAsync();
    }

    private void AlCambiarPropiedades(GlobalSystemMediaTransportControlsSession s, MediaPropertiesChangedEventArgs e)
        => ui.InvokeAsync(() => _ = LeerPropiedadesAsync());
    private void AlCambiarReproduccion(GlobalSystemMediaTransportControlsSession s, PlaybackInfoChangedEventArgs e)
        => ui.InvokeAsync(LeerReproduccion);
    private void AlCambiarLinea(GlobalSystemMediaTransportControlsSession s, TimelinePropertiesChangedEventArgs e)
        => ui.InvokeAsync(LeerLinea);

    private async Task LeerPropiedadesAsync()
    {
        if (sesion is null) return;
        try
        {
            var p = await sesion.TryGetMediaPropertiesAsync();
            var nuevo = p.Title ?? "";
            var cambio = nuevo != Titulo || (p.Artist ?? "") != Artista;
            Titulo = string.IsNullOrWhiteSpace(nuevo) ? "Sin título" : nuevo;
            Artista = p.Artist ?? "";
            HayPista = !string.IsNullOrWhiteSpace(nuevo);
            Caratula = p.Thumbnail is null ? null : await CargarImagenAsync(p.Thumbnail);
            if (cambio && HayPista && Reproduciendo) PistaCambiada?.Invoke();
        }
        catch { /* la sesión puede desaparecer mientras leemos */ }
    }

    private static async Task<ImageSource?> CargarImagenAsync(Windows.Storage.Streams.IRandomAccessStreamReference referencia)
    {
        try
        {
            using var flujo = await referencia.OpenReadAsync();
            using var copia = new MemoryStream();
            await flujo.AsStreamForRead().CopyToAsync(copia);
            copia.Position = 0;
            var imagen = new BitmapImage();
            imagen.BeginInit();
            imagen.CacheOption = BitmapCacheOption.OnLoad;
            imagen.StreamSource = copia;
            imagen.EndInit();
            imagen.Freeze();
            return imagen;
        }
        catch { return null; }
    }

    private void LeerReproduccion()
    {
        var info = sesion?.GetPlaybackInfo();
        Reproduciendo = info?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
        LeerLinea();
    }

    private void LeerLinea()
    {
        var linea = sesion?.GetTimelineProperties();
        if (linea is null) return;
        Duracion = (linea.EndTime - linea.StartTime).TotalSeconds;
        posicionBase = linea.Position.TotalSeconds;
        fechaBase = linea.LastUpdatedTime == default ? DateTimeOffset.Now : linea.LastUpdatedTime;
        Avisar(nameof(Posicion), nameof(Progreso));
    }

    private static string NombreAplicacion(string id)
    {
        var minus = id.ToLowerInvariant();
        if (minus.Contains("spotify")) return "Spotify";
        if (minus.Contains("chrome")) return "Chrome";
        if (minus.Contains("msedge")) return "Edge";
        if (minus.Contains("firefox")) return "Firefox";
        if (minus.Contains("zunemusic") || minus.Contains("media")) return "Reproductor multimedia";
        return Path.GetFileNameWithoutExtension(id);
    }

    // Controles
    public async void AlternarReproduccion() { if (sesion is not null) await sesion.TryTogglePlayPauseAsync(); }
    public async void Siguiente() { if (sesion is not null) await sesion.TrySkipNextAsync(); }
    public async void Anterior() { if (sesion is not null) await sesion.TrySkipPreviousAsync(); }

    public async void Buscar(double fraccion)
    {
        if (sesion is null || Duracion <= 0) return;
        var segundos = Math.Clamp(fraccion, 0, 1) * Duracion;
        await sesion.TryChangePlaybackPositionAsync((long)(segundos * TimeSpan.TicksPerSecond));
    }
}
