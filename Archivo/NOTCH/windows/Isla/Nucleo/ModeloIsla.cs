// Cerebro de la isla: combina los servicios, decide qué mostrar por prioridad
// y gestiona expansión, avisos temporales y pestañas. Equivale a ModeloNotch.swift.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Media;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Isla.Servicios;

namespace Isla.Nucleo;

public enum EstadoIsla { Cerrado, Compacto, Aviso, Expandido }
public enum ActividadCompacta { Ninguna, Temporizador, Reunion, Agentes, Multimedia }
public enum Pestana { Inicio, Agentes, Calendario, Recordatorios, Temporizador, Bandeja, Portapapeles }

/// Notificación breve que aparece unos segundos y desaparece sola.
public sealed class AvisoTemporal
{
    public required string Glifo { get; init; }   // icono de Segoe Fluent Icons
    public required string Titulo { get; init; }
    public string Detalle { get; init; } = "";
    public Brush Color { get; init; } = Brushes.White;
    public string? Valor { get; init; }
    public ImageSource? Imagen { get; init; }
    /// No lo pisa un aviso normal; si coinciden varios importantes, hacen cola.
    public bool Importante { get; init; }
    /// Pestaña que se abre al pulsarlo.
    public Pestana? Pestana { get; init; }
}

public static class Glifos
{
    public const string Musica = "\uE8D6", Calendario = "\uE787", Lista = "\uE9D5", Reloj = "\uE916",
        Bandeja = "\uE8B7", Portapapeles = "\uE77F", Inicio = "\uE80F", Ajustes = "\uE713", Rayo = "\uE945",
        Bateria = "\uE856", Reproducir = "\uE768", Pausa = "\uE769", Siguiente = "\uE893", Anterior = "\uE892",
        Detener = "\uE71A", Video = "\uE714", Hecho = "\uE73E", Circulo = "\uEA3A", Recordatorio = "\uE823",
        Agente = "\uE99A", Atencion = "\uE7BA";
}

public sealed class ModeloIsla : Observable
{
    public ServicioMultimedia Multimedia { get; } = new();
    public ServicioCalendario Calendario { get; } = new();
    public ServicioRecordatorios Recordatorios { get; } = new();
    public ServicioBateria Bateria { get; } = new();
    public ServicioTemporizador Temporizador { get; } = new();
    public ServicioPortapapeles Portapapeles { get; } = new();
    public BandejaArchivos Bandeja { get; } = new();
    public ServicioAgentes Agentes { get; } = new();

    private bool expandido, soltandoArchivos;
    private AvisoTemporal? aviso;
    private Pestana pestana = Pestana.Inicio;
    private EstadoIsla estado = EstadoIsla.Cerrado;
    private ActividadCompacta actividad = ActividadCompacta.Ninguna;
    private EventoCalendario? eventoInminente;
    private string? ultimoEventoAvisado;
    private readonly Queue<(AvisoTemporal Aviso, double Segundos)> avisosEnCola = new();

    private readonly DispatcherTimer relojRaton = new();
    private readonly DispatcherTimer relojAviso = new();
    private readonly DispatcherTimer relojRevision = new() { Interval = TimeSpan.FromSeconds(20) };

    public Pestana Pestana { get => pestana; set => Asignar(ref pestana, value); }
    public AvisoTemporal? Aviso { get => aviso; private set { Asignar(ref aviso, value); Recalcular(); } }
    public bool SoltandoArchivos { get => soltandoArchivos; set => Asignar(ref soltandoArchivos, value); }
    public EstadoIsla Estado { get => estado; private set => Asignar(ref estado, value); }
    public ActividadCompacta Actividad { get => actividad; private set => Asignar(ref actividad, value); }

    /// Se lanza cuando cambia el estado (la ventana anima el tamaño).
    public event Action? EstadoCambiado;
    public event Action? AbrirAjustes;

    // Píldora flotante (estilo Dynamic Island): tamaño y radio por estado, en píxeles independientes del DPI.
    public Size Tamano => Estado switch
    {
        EstadoIsla.Cerrado => new Size(124, 34),
        EstadoIsla.Compacto => new Size(280, 36),
        EstadoIsla.Aviso => new Size(380, 84),
        _ => new Size(640, 272)
    };

    public double Radio => Estado switch
    {
        EstadoIsla.Cerrado => 17,
        EstadoIsla.Compacto => 18,
        EstadoIsla.Aviso => 32,
        _ => 38
    };

    /// Con el ajuste activado, la píldora se desvanece cuando no hay nada que mostrar.
    public bool OcultaEnReposo => Estado == EstadoIsla.Cerrado && Ajustes.Actual.OcultarEnReposo;

    // Contenido de la vista compacta
    public string GlifoCompacto => Actividad switch
    {
        ActividadCompacta.Temporizador => Glifos.Reloj,
        ActividadCompacta.Reunion => Glifos.Calendario,
        ActividadCompacta.Agentes => Glifos.Atencion,
        _ => Glifos.Musica
    };

    public Brush ColorCompacto => Actividad switch
    {
        ActividadCompacta.Temporizador => Brushes.Orange,
        ActividadCompacta.Reunion => Brushes.DeepSkyBlue,
        ActividadCompacta.Agentes => Agentes.HayEsperando ? Brushes.Gold : Brushes.White,
        _ => Brushes.HotPink
    };

    public string TextoCompacto => Actividad switch
    {
        ActividadCompacta.Temporizador => Temporizador.Texto,
        ActividadCompacta.Reunion => eventoInminente is { } e ? Formato.Relativo(e.Inicio) : "",
        ActividadCompacta.Agentes => Agentes.HayEsperando ? "Te necesita" : Formato.Tokens(Agentes.TokensEnCurso),
        _ => ""
    };

    // Si suena música mientras trabaja un agente, la carátula queda a la izquierda y el anillo a la derecha.
    private bool Sonando => Ajustes.Actual.MostrarMultimedia && Multimedia.HayPista && Multimedia.Reproduciendo;
    private bool AgenteTrabajando => Actividad == ActividadCompacta.Agentes && !Agentes.HayEsperando;
    public bool CompactoCaratula => Actividad == ActividadCompacta.Multimedia || (Actividad == ActividadCompacta.Agentes && Sonando);
    public bool CompactoAnilloIzquierdo => AgenteTrabajando && !Sonando;
    public bool CompactoGlifo => !CompactoCaratula && !CompactoAnilloIzquierdo;
    public bool CompactoEcualizador => Actividad == ActividadCompacta.Multimedia;
    public bool CompactoAnilloDerecho => AgenteTrabajando && Sonando;
    public bool CompactoTexto => !CompactoEcualizador && !CompactoAnilloDerecho;

    public ModeloIsla()
    {
        foreach (INotifyPropertyChanged s in new INotifyPropertyChanged[] { Multimedia, Temporizador, Calendario, Agentes })
            s.PropertyChanged += (_, _) => Recalcular();
        Calendario.Eventos.CollectionChanged += (_, _) => Recalcular();

        relojRaton.Tick += (_, _) => { relojRaton.Stop(); accionRaton?.Invoke(); };
        relojAviso.Tick += (_, _) => { relojAviso.Stop(); Aviso = null;
            if (avisosEnCola.TryDequeue(out var s)) MostrarAviso(s.Aviso, s.Segundos); };
        relojRevision.Tick += (_, _) => { Recalcular(); RevisarEventosYRecordatorios(); };
        relojRevision.Start();
        ConectarAvisos();
        Comandos();
    }

    public async void Iniciar()
    {
        Agentes.Iniciar();
        await Multimedia.IniciarAsync();
        await Calendario.IniciarAsync();
        Recalcular();
    }

    private void Recalcular()
    {
        var a = Ajustes.Actual;
        eventoInminente = a.MostrarCalendario ? Calendario.EventoInminente(a.MinutosAvisoEvento) : null;
        Actividad = Temporizador.Activo ? ActividadCompacta.Temporizador
            : eventoInminente is not null ? ActividadCompacta.Reunion
            : a.MostrarAgentes && Agentes.HayActivas ? ActividadCompacta.Agentes
            : Sonando ? ActividadCompacta.Multimedia
            : ActividadCompacta.Ninguna;

        var nuevo = expandido ? EstadoIsla.Expandido
            : Aviso is not null ? EstadoIsla.Aviso
            : Actividad != ActividadCompacta.Ninguna ? EstadoIsla.Compacto
            : EstadoIsla.Cerrado;

        Avisar(nameof(GlifoCompacto), nameof(ColorCompacto), nameof(TextoCompacto), nameof(CompactoCaratula),
               nameof(CompactoAnilloIzquierdo), nameof(CompactoGlifo), nameof(CompactoEcualizador), nameof(CompactoAnilloDerecho), nameof(CompactoTexto));
        if (nuevo == Estado) return;
        Estado = nuevo;
        Avisar(nameof(Tamano), nameof(Radio), nameof(OcultaEnReposo));
        EstadoCambiado?.Invoke();
    }

    // MARK: Interacción

    private Action? accionRaton;

    public void Expandir(Pestana? nueva = null)
    {
        relojRaton.Stop();
        if (nueva is { } p) Pestana = p;
        expandido = true;
        Recalcular();
    }

    public void Contraer()
    {
        relojRaton.Stop();
        expandido = false;
        Recalcular();
    }

    public void RatonEntra()
    {
        relojRaton.Stop();
        if (expandido || !Ajustes.Actual.ExpandirAlPasar) return;
        Programar(Ajustes.Actual.RetardoExpansionMs, () => Expandir());
    }

    public void RatonSale()
    {
        relojRaton.Stop();
        if (expandido && !SoltandoArchivos) Programar(350, Contraer);
    }

    private void Programar(int ms, Action accion)
    {
        accionRaton = accion;
        relojRaton.Interval = TimeSpan.FromMilliseconds(Math.Max(ms, 1));
        relojRaton.Start();
    }

    /// Pulsar la isla: si hay un aviso con pestaña propia, se abre esa.
    public void Pulsar()
    {
        if (!expandido) Expandir(Aviso?.Pestana);
    }

    public void MostrarAviso(AvisoTemporal nuevo, double segundos = 3.5)
    {
        if (Aviso is { Importante: true })
        {
            if (nuevo.Importante) avisosEnCola.Enqueue((nuevo, segundos));
            return;
        }
        relojAviso.Stop();
        Aviso = nuevo;
        relojAviso.Interval = TimeSpan.FromSeconds(segundos);
        relojAviso.Start();
    }

    // MARK: Avisos automáticos

    private void ConectarAvisos()
    {
        Bateria.ConexionCambiada += (conectado, nivel) =>
        {
            if (conectado && Ajustes.Actual.AvisosBateria)
                MostrarAviso(new AvisoTemporal { Glifo = Glifos.Rayo, Titulo = "Cargando", Detalle = $"Batería al {nivel} %",
                                                 Color = Brushes.LimeGreen, Valor = $"{nivel} %" });
        };
        Bateria.Baja += nivel =>
        {
            if (Ajustes.Actual.AvisosBateria)
                MostrarAviso(new AvisoTemporal { Glifo = Glifos.Bateria, Titulo = "Batería baja",
                                                 Detalle = $"Queda un {nivel} %. Conecta el cargador.",
                                                 Color = Brushes.Red, Valor = $"{nivel} %" }, 6);
        };
        Bateria.Completa += () =>
        {
            if (Ajustes.Actual.AvisosBateria)
                MostrarAviso(new AvisoTemporal { Glifo = Glifos.Rayo, Titulo = "Batería cargada",
                                                 Detalle = "Ya puedes desconectar el cargador.", Color = Brushes.LimeGreen, Valor = "100 %" });
        };
        Temporizador.Terminado += modo =>
        {
            SystemSounds.Asterisk.Play();
            var (titulo, detalle) = modo switch
            {
                ModoTemporizador.PomodoroTrabajo => ("¡Pomodoro completado!", "Tómate 5 minutos de descanso."),
                ModoTemporizador.PomodoroDescanso => ("Descanso terminado", "¿Otro pomodoro?"),
                _ => ("Temporizador terminado", "Se ha acabado el tiempo.")
            };
            MostrarAviso(new AvisoTemporal { Glifo = Glifos.Reloj, Titulo = titulo, Detalle = detalle, Color = Brushes.Orange }, 6);
        };
        Agentes.Terminado += s =>
        {
            if (!Ajustes.Actual.AvisosAgentes) return;
            if (s.AcaboBien && Ajustes.Actual.SonidoAgentes) SystemSounds.Asterisk.Play();
            MostrarAviso(new AvisoTemporal
            {
                Glifo = s.AcaboBien ? Glifos.Hecho : Glifos.Detener, Titulo = s.Titulo,
                Detalle = s.AcaboBien ? $"{s.NombreAgente} ha terminado" : $"{s.NombreAgente} se ha detenido",
                Color = s.AcaboBien ? Brushes.LimeGreen : Brushes.Gray,
                Valor = s.TokensTurno > 0 ? $"{Formato.Tokens(s.TokensTurno)} tokens" : null,
                Importante = true, Pestana = Nucleo.Pestana.Agentes
            }, 6);
        };
        Agentes.Esperando += s =>
        {
            if (!Ajustes.Actual.AvisosAgentes) return;
            if (Ajustes.Actual.SonidoAgentes) SystemSounds.Exclamation.Play();
            MostrarAviso(new AvisoTemporal { Glifo = Glifos.Atencion, Titulo = s.Titulo, Detalle = $"{s.NombreAgente} necesita tu respuesta",
                                             Color = Brushes.Gold, Importante = true, Pestana = Nucleo.Pestana.Agentes }, 8);
        };
        Multimedia.PistaCambiada += () =>
        {
            if (!Ajustes.Actual.MostrarMultimedia || !Ajustes.Actual.AvisoCancion || expandido) return;
            MostrarAviso(new AvisoTemporal { Glifo = Glifos.Musica, Titulo = Multimedia.Titulo, Detalle = Multimedia.Artista,
                                             Color = Brushes.HotPink, Imagen = Multimedia.Caratula });
        };
    }

    private void RevisarEventosYRecordatorios()
    {
        if (eventoInminente is { } e && e.Id != ultimoEventoAvisado && e.Inicio > DateTime.Now)
        {
            ultimoEventoAvisado = e.Id;
            var minutos = Math.Max(1, (int)(e.Inicio - DateTime.Now).TotalMinutes);
            MostrarAviso(new AvisoTemporal { Glifo = Glifos.Calendario, Titulo = e.Titulo, Detalle = $"Empieza en {minutos} min",
                                             Color = Brushes.DeepSkyBlue, Valor = $"{minutos} min" }, 6);
            return;
        }
        foreach (var r in Recordatorios.RecogerVencidos())
        {
            SystemSounds.Asterisk.Play();
            MostrarAviso(new AvisoTemporal { Glifo = Glifos.Recordatorio, Titulo = r.Titulo, Detalle = "Recordatorio",
                                             Color = Brushes.Orange }, 8);
            break;
        }
    }

    // MARK: Comandos para la vista

    public Comando CmdAlternar { get; private set; } = null!;
    public Comando CmdSiguiente { get; private set; } = null!;
    public Comando CmdAnterior { get; private set; } = null!;
    public Comando CmdTemporizador { get; private set; } = null!;
    public Comando CmdPomodoro { get; private set; } = null!;
    public Comando CmdPausa { get; private set; } = null!;
    public Comando CmdDetener { get; private set; } = null!;
    public Comando CmdSumar { get; private set; } = null!;
    public Comando CmdCompletar { get; private set; } = null!;
    public Comando CmdUnirse { get; private set; } = null!;
    public Comando CmdCopiar { get; private set; } = null!;
    public Comando CmdAbrirArchivo { get; private set; } = null!;
    public Comando CmdMostrarArchivo { get; private set; } = null!;
    public Comando CmdQuitarArchivo { get; private set; } = null!;
    public Comando CmdVaciarBandeja { get; private set; } = null!;
    public Comando CmdAjustes { get; private set; } = null!;
    public Comando CmdAlternarAgente { get; private set; } = null!;

    private void Comandos()
    {
        CmdAlternar = new(_ => Multimedia.AlternarReproduccion());
        CmdSiguiente = new(_ => Multimedia.Siguiente());
        CmdAnterior = new(_ => Multimedia.Anterior());
        CmdTemporizador = new(p => Temporizador.Iniciar(Convert.ToDouble(p, Formato.Es)));
        CmdPomodoro = new(_ => Temporizador.IniciarPomodoro());
        CmdPausa = new(_ => Temporizador.AlternarPausa());
        CmdDetener = new(_ => Temporizador.Detener());
        CmdSumar = new(p => Temporizador.Sumar(Convert.ToDouble(p, Formato.Es)));
        CmdCompletar = new(p => { if (p is Recordatorio r) Recordatorios.Completar(r); });
        CmdUnirse = new(p =>
        {
            if (p is EventoCalendario { EnlaceReunion: { } url })
                Process.Start(new ProcessStartInfo(url.AbsoluteUri) { UseShellExecute = true });
        });
        CmdCopiar = new(p => { if (p is string t) Portapapeles.Copiar(t); });
        CmdAbrirArchivo = new(p => { if (p is ArchivoBandeja a) BandejaArchivos.Abrir(a); });
        CmdMostrarArchivo = new(p => { if (p is ArchivoBandeja a) BandejaArchivos.MostrarEnExplorador(a); });
        CmdQuitarArchivo = new(p => { if (p is ArchivoBandeja a) Bandeja.Quitar(a); });
        CmdVaciarBandeja = new(_ => Bandeja.Vaciar());
        CmdAlternarAgente = new(p => { if (p is FilaAgente f) Agentes.Alternar(f); });
        CmdAjustes = new(_ => { Contraer(); AbrirAjustes?.Invoke(); });
    }
}
