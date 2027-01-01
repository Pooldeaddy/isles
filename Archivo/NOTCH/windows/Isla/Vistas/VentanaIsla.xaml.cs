// Ventana transparente, centrada arriba y siempre visible, que aloja la isla.
// Anima tamaño y radios al cambiar de estado y gestiona ratón, arrastrar y soltar.
using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Isla.Nucleo;
using Isla.Servicios;
using Pantalla = System.Windows.Forms.Screen;

namespace Isla.Vistas;

public partial class VentanaIsla : Window
{
    private readonly ModeloIsla modelo;
    private Point? inicioArrastre;
    private bool animando;
    private Pantalla pantalla = Pantalla.PrimaryScreen!;
    private Pantalla? candidata;
    private readonly DispatcherTimer relojPantalla = new() { Interval = TimeSpan.FromMilliseconds(250) };

    public VentanaIsla(ModeloIsla modelo)
    {
        InitializeComponent();
        this.modelo = modelo;
        DataContext = modelo;

        modelo.EstadoCambiado += Animar;
        modelo.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(ModeloIsla.SoltandoArchivos))
                Forma.Borde = modelo.SoltandoArchivos ? Brushes.DodgerBlue : null;
        };

        TextoPortapapelesVacio.Text = Ajustes.Actual.HistorialPortapapeles
            ? "Aún no has copiado nada"
            : "El historial del portapapeles está desactivado.\nActívalo en Ajustes.";

        SourceInitialized += (_, _) =>
        {
            OcultarDeAltTab();
            modelo.Portapapeles.Conectar(this);
        };
        Loaded += (_, _) => { ElegirPantalla(); Colocar(); Animar(); relojPantalla.Start(); };
        DpiChanged += (_, _) => Dispatcher.BeginInvoke(Colocar);      // tras mudarse a un monitor con otra escala
        Microsoft.Win32.SystemEvents.DisplaySettingsChanged += AlCambiarMonitores;
        Closed += (_, _) => Microsoft.Win32.SystemEvents.DisplaySettingsChanged -= AlCambiarMonitores;
        Ajustes.PosicionCambiada += () => { ElegirPantalla(); Colocar(); Animar(); };
        relojPantalla.Tick += (_, _) => VigilarPantalla();
        CompositionTarget.Rendering += (_, _) => { if (animando) ActualizarRecorte(); };
    }

    // ── Posición y pantalla ──

    private void AlCambiarMonitores(object? s, EventArgs e) => Dispatcher.BeginInvoke(() => { ElegirPantalla(); Colocar(); });

    private static Pantalla PantallaDelCursor() => Pantalla.FromPoint(System.Windows.Forms.Cursor.Position);

    private void ElegirPantalla() =>
        pantalla = Ajustes.Actual.SeguirCursor ? PantallaDelCursor() : Pantalla.PrimaryScreen!;

    /// La isla se muda cuando el cursor lleva un momento en otra pantalla (no si solo pasa por ella).
    private void VigilarPantalla()
    {
        if (!Ajustes.Actual.SeguirCursor || modelo.Estado == EstadoIsla.Expandido) { candidata = null; return; }
        var actual = PantallaDelCursor();
        if (actual.DeviceName == pantalla.DeviceName) { candidata = null; return; }
        if (candidata?.DeviceName != actual.DeviceName) { candidata = actual; return; }
        candidata = null;
        pantalla = actual;
        Colocar();
        BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(180)));
    }

    private static double Horizontal => Math.Clamp(Ajustes.Actual.PosicionHorizontal, -1, 1);

    /// Coloca la ventana en píxeles físicos: es la única forma fiable con monitores de distinta escala.
    private void Colocar()
    {
        Isla.Margin = new Thickness(0, Math.Clamp(Ajustes.Actual.SeparacionBorde, 0, 80), 0, 0);
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero) return;
        var marco = pantalla.Bounds;
        var monitor = MonitorFromPoint(new PuntoWin { X = marco.Left + 1, Y = marco.Top + 1 }, 2);
        var escala = GetDpiForMonitor(monitor, 0, out var dpi, out _) == 0 ? dpi / 96.0 : 1;
        var libre = Math.Max(0, marco.Width - (AnchoExpandida + 16) * escala);
        var x = marco.Left + (marco.Width - Width * escala) / 2 + Horizontal * libre / 2;
        SetWindowPos(hwnd, IntPtr.Zero, (int)Math.Round(x), marco.Top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    }

    private const double AnchoExpandida = 640;
    private const uint SWP_NOSIZE = 0x1, SWP_NOZORDER = 0x4, SWP_NOACTIVATE = 0x10;
    [StructLayout(LayoutKind.Sequential)] private struct PuntoWin { public int X, Y; }
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(PuntoWin punto, uint opciones);
    [DllImport("shcore.dll")] private static extern int GetDpiForMonitor(IntPtr monitor, int tipo, out uint x, out uint y);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr tras, int x, int y, int ancho, int alto, uint opciones);

    // ── Animación de estados ──

    private void Animar()
    {
        var tamano = modelo.Tamano;
        var duracion = TimeSpan.FromMilliseconds(modelo.Estado == EstadoIsla.Expandido ? 420 : 340);
        IEasingFunction muelle = new BackEase { Amplitude = 0.25, EasingMode = EasingMode.EaseOut };

        DoubleAnimation A(double hasta) => new(hasta, duracion) { EasingFunction = muelle };

        animando = true;
        var ancho = A(tamano.Width);
        ancho.Completed += (_, _) => { animando = false; ActualizarRecorte(); };
        Isla.BeginAnimation(WidthProperty, ancho);
        Isla.BeginAnimation(HeightProperty, A(tamano.Height));
        // Dentro de la ventana, la isla se arrima al lado elegido: crece desde el borde y no se sale.
        Desplazamiento.BeginAnimation(TranslateTransform.XProperty, A(Horizontal * (AnchoExpandida - tamano.Width) / 2));
        Forma.BeginAnimation(FormaIsla.RadioProperty, A(modelo.Radio));
        Sombra.BeginAnimation(System.Windows.Media.Effects.DropShadowEffect.OpacityProperty,
            new DoubleAnimation(modelo.Estado == EstadoIsla.Expandido ? 0.55 : 0.35, duracion));
        // Oculta en reposo: casi transparente (0.02) para seguir detectando el cursor encima.
        Isla.BeginAnimation(OpacityProperty, new DoubleAnimation(modelo.OcultaEnReposo ? 0.02 : 1, duracion));

        // El contenido aparece con un ligero fundido tras empezar a crecer.
        // Empieza invisible desde el primer instante para que nada asome mientras cambia de tamaño.
        var fundido = new DoubleAnimationUsingKeyFrames();
        fundido.KeyFrames.Add(new DiscreteDoubleKeyFrame(0, KeyTime.FromTimeSpan(TimeSpan.Zero)));
        fundido.KeyFrames.Add(new DiscreteDoubleKeyFrame(0, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(90))));
        fundido.KeyFrames.Add(new LinearDoubleKeyFrame(1, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(350))));
        Contenido.BeginAnimation(OpacityProperty, fundido);
    }

    /// Recorta el contenido con la misma forma de la isla mientras cambia de tamaño.
    private void ActualizarRecorte() =>
        Contenido.Clip = FormaIsla.Crear(Isla.ActualWidth, Isla.ActualHeight, Forma.Radio);

    // ── Ratón ──

    private void AlEntrar(object s, MouseEventArgs e) => modelo.RatonEntra();
    private void AlSalir(object s, MouseEventArgs e) => modelo.RatonSale();

    private void AlPulsar(object s, MouseButtonEventArgs e)
    {
        modelo.Pulsar();
    }

    private void AlPulsarProgreso(object s, MouseButtonEventArgs e)
    {
        var barra = (FrameworkElement)s;
        modelo.Multimedia.Buscar(e.GetPosition(barra).X / barra.ActualWidth);
        e.Handled = true;
    }

    protected override void OnDeactivated(EventArgs e)
    {
        base.OnDeactivated(e);
        modelo.Contraer();   // clic fuera de la isla
    }

    // ── Recordatorios ──

    private void AlTeclearRecordatorio(object s, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        modelo.Recordatorios.Crear(CampoRecordatorio.Text);
        CampoRecordatorio.Clear();
    }

    // ── Arrastrar y soltar hacia la isla ──

    private void AlArrastrarEncima(object s, DragEventArgs e)
    {
        if (!e.Data.GetDataPresent(DataFormats.FileDrop)) return;
        modelo.SoltandoArchivos = true;
        modelo.Expandir(Pestana.Bandeja);
    }

    private void AlArrastrarFuera(object s, DragEventArgs e) => modelo.SoltandoArchivos = false;

    private void AlSoltar(object s, DragEventArgs e)
    {
        modelo.SoltandoArchivos = false;
        if (e.Data.GetData(DataFormats.FileDrop) is string[] rutas)
        {
            modelo.Bandeja.Anadir(rutas);
            modelo.Expandir(Pestana.Bandeja);
        }
    }

    // ── Arrastrar desde la bandeja hacia fuera ──

    private void AlEmpezarArrastreArchivo(object s, MouseButtonEventArgs e) => inicioArrastre = e.GetPosition(this);

    private void AlMoverArchivo(object s, MouseEventArgs e)
    {
        if (inicioArrastre is not { } inicio || e.LeftButton != MouseButtonState.Pressed) return;
        var delta = e.GetPosition(this) - inicio;
        if (Math.Abs(delta.X) < SystemParameters.MinimumHorizontalDragDistance &&
            Math.Abs(delta.Y) < SystemParameters.MinimumVerticalDragDistance) return;
        inicioArrastre = null;
        if (((FrameworkElement)s).Tag is ArchivoBandeja archivo)
            DragDrop.DoDragDrop((DependencyObject)s, new DataObject(DataFormats.FileDrop, new[] { archivo.Ruta }),
                                DragDropEffects.Copy | DragDropEffects.Move);
    }

    private static ArchivoBandeja? ArchivoDe(object s) =>
        ((s as MenuItem)?.Parent as ContextMenu)?.PlacementTarget is FrameworkElement { Tag: ArchivoBandeja a } ? a : null;

    private void AlMenuAbrir(object s, RoutedEventArgs e) { if (ArchivoDe(s) is { } a) BandejaArchivos.Abrir(a); }
    private void AlMenuMostrar(object s, RoutedEventArgs e) { if (ArchivoDe(s) is { } a) BandejaArchivos.MostrarEnExplorador(a); }
    private void AlMenuQuitar(object s, RoutedEventArgs e) { if (ArchivoDe(s) is { } a) modelo.Bandeja.Quitar(a); }

    // ── Que no aparezca en Alt+Tab ──

    private const int GWL_EXSTYLE = -20, WS_EX_TOOLWINDOW = 0x80;
    [DllImport("user32.dll")] private static extern int GetWindowLong(IntPtr hwnd, int indice);
    [DllImport("user32.dll")] private static extern int SetWindowLong(IntPtr hwnd, int indice, int valor);

    private void OcultarDeAltTab()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        SetWindowLong(hwnd, GWL_EXSTYLE, GetWindowLong(hwnd, GWL_EXSTYLE) | WS_EX_TOOLWINDOW);
    }
}
