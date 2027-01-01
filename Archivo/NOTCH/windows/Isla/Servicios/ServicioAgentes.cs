// Agentes de programación: publica las sesiones de Claude Code y Codex y avisa cuando terminan
// o cuando necesitan una respuesta. Equivale a ServicioAgentes.swift.
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Media;
using System.Windows.Threading;
using Isla.Nucleo;

namespace Isla.Servicios;

/// Una tarea del plan, lista para mostrar.
public sealed record FilaTarea(string Texto, string Glifo, double Opacidad);

/// Una sesión en la pestaña «Agentes». Se actualiza en el sitio para no cortar las animaciones.
public sealed class FilaAgente(SesionAgente sesion) : Observable
{
    public static readonly Brush ColorClaude = Pincel(0xDE, 0x7D, 0x59), ColorCodex = Pincel(0x5C, 0xCC, 0xAD);
    private static Brush Pincel(byte r, byte g, byte b)
    {
        var p = new SolidColorBrush(System.Windows.Media.Color.FromRgb(r, g, b));
        p.Freeze();
        return p;
    }

    private bool desplegada;
    public SesionAgente Sesion { get; private set; } = sesion;
    public string Id => Sesion.Id;
    public bool Desplegada { get => desplegada; set { if (Asignar(ref desplegada, value)) Avisar(nameof(VerTareas)); } }
    public bool VerTareas => Desplegada && Sesion.Tareas.Count > 0;

    public string Titulo => Sesion.Titulo;
    public bool Trabajando => Sesion.Estado == EstadoAgente.Trabajando;
    public Brush Color => Sesion.Agente == Agente.Claude ? ColorClaude : ColorCodex;
    public Brush ColorEstado => Sesion.Estado switch
    {
        EstadoAgente.Trabajando => Color,
        EstadoAgente.Esperando => Brushes.Gold,
        _ => Brushes.Gray
    };
    public string Glifo => Sesion.Estado == EstadoAgente.Esperando ? Glifos.Atencion : Glifos.Agente;

    public string Subtitulo
    {
        get
        {
            if (Sesion.Estado != EstadoAgente.Libre && Sesion.TareaActual is { } actual)
                return $"{Math.Min(Sesion.TareasHechas + 1, Sesion.Tareas.Count)} de {Sesion.Tareas.Count} · {actual}";
            return string.Join(" · ", new[] { Sesion.NombreAgente, Sesion.Proyecto == Sesion.Titulo ? "" : Sesion.Proyecto, Sesion.Modelo }
                .Where(t => t.Length > 0));
        }
    }

    public string TextoEstado => Sesion.Estado switch
    {
        EstadoAgente.Trabajando => Sesion.InicioTurno is { } i ? Formato.Duracion((DateTime.UtcNow - i).TotalSeconds) : "Trabajando",
        EstadoAgente.Esperando => "Te necesita",
        _ => Hace(DateTime.UtcNow - Sesion.UltimaActividad)
    };

    public string TextoTokens
    {
        get
        {
            if (Sesion.TokensContexto == 0) return "";
            var contexto = $"{Formato.Tokens(Sesion.TokensContexto)} contexto";
            return Sesion.TokensTurno == 0 ? contexto
                : $"{(Sesion.RecuentoParcial ? "+" : "")}{Formato.Tokens(Sesion.TokensTurno)} generados · {contexto}";
        }
    }

    public IReadOnlyList<FilaTarea> Tareas => Sesion.Tareas.Select(t => new FilaTarea(t.Texto,
        t.Estado == EstadoTarea.Hecha ? Glifos.Hecho : t.Estado == EstadoTarea.EnCurso ? Glifos.Reproducir : Glifos.Circulo,
        t.Estado == EstadoTarea.EnCurso ? 1 : 0.55)).ToList();

    public void Actualizar(SesionAgente nueva)
    {
        var tareasCambian = !nueva.Tareas.SequenceEqual(Sesion.Tareas);
        Sesion = nueva;
        Avisar(nameof(Titulo), nameof(Trabajando), nameof(ColorEstado), nameof(Glifo), nameof(Subtitulo),
               nameof(TextoEstado), nameof(TextoTokens), nameof(VerTareas));
        if (tareasCambian) Avisar(nameof(Tareas));
    }

    public void AvanzarReloj() => Avisar(nameof(TextoEstado));

    private static string Hace(TimeSpan t) => t.TotalMinutes < 1 ? "Terminado ahora"
        : t.TotalMinutes < 60 ? $"hace {(int)t.TotalMinutes} min"
        : t.TotalHours < 48 ? $"hace {(int)t.TotalHours} h"
        : $"hace {(int)t.TotalDays} días";
}

public sealed class ServicioAgentes : Observable
{
    public ObservableCollection<FilaAgente> Filas { get; } = [];
    public event Action<SesionAgente>? Terminado;
    public event Action<SesionAgente>? Esperando;

    private readonly LectorAgentes lector = new();
    private readonly DispatcherTimer reloj = new() { Interval = TimeSpan.FromSeconds(1) };
    private List<SesionAgente> sesiones = [];
    private readonly HashSet<string> enMarcha = [], posibleFin = [];
    private bool leyendo, primeraLectura = true, turnoLectura = true;
    private string? elegida;      // null: automática; "": ninguna

    public ServicioAgentes() => reloj.Tick += async (_, _) => await PulsoAsync();

    public void Iniciar() => reloj.Start();

    public IEnumerable<SesionAgente> Trabajando => sesiones.Where(s => s.Estado == EstadoAgente.Trabajando);
    public bool HayEsperando => sesiones.Any(s => s.Estado == EstadoAgente.Esperando);
    public bool HayActivas => sesiones.Any(s => s.Estado != EstadoAgente.Libre);
    public bool Vacio => sesiones.Count == 0;
    public long TokensEnCurso => sesiones.Where(s => s.Estado != EstadoAgente.Libre).Sum(s => s.TokensTurno);
    public string TextoAnillo => Trabajando.Count() is > 1 and var n ? n.ToString() : "";
    public Brush ColorAnillo => Trabajando.FirstOrDefault()?.Agente == Agente.Codex ? FilaAgente.ColorCodex : FilaAgente.ColorClaude;

    public string Resumen
    {
        get
        {
            var esperando = sesiones.Count(s => s.Estado == EstadoAgente.Esperando);
            var trabajando = Trabajando.Count();
            if (esperando + trabajando == 0) return Vacio ? "" : "Todo terminado";
            return string.Join(" · ", new[]
            {
                esperando > 0 ? $"{esperando} esperando respuesta" : "",
                trabajando > 0 ? $"{trabajando} trabajando" : "",
                $"{Formato.Tokens(TokensEnCurso)} tokens generados"
            }.Where(t => t.Length > 0));
        }
    }

    public void Alternar(FilaAgente fila)
    {
        elegida = fila.Desplegada ? "" : fila.Id;
        Desplegar();
    }

    private void Desplegar()
    {
        var id = elegida ?? sesiones.FirstOrDefault(s => s.Estado != EstadoAgente.Libre)?.Id;
        foreach (var f in Filas) f.Desplegada = f.Id == id;
    }

    /// Cada segundo avanza el reloj de las filas; cada dos, vuelve a leer.
    private async Task PulsoAsync()
    {
        foreach (var f in Filas) f.AvanzarReloj();
        turnoLectura = !turnoLectura;
        if (turnoLectura || leyendo) return;

        if (!Ajustes.Actual.MostrarAgentes)
        {
            primeraLectura = true;
            if (sesiones.Count > 0) Publicar([]);
            return;
        }
        leyendo = true;
        try { Recibir(await Task.Run(lector.Leer)); }
        catch (Exception e) { System.Diagnostics.Debug.WriteLine($"Agentes: {e.Message}"); }
        finally { leyendo = false; }
    }

    private void Recibir(List<SesionAgente> nuevas)
    {
        var anteriores = sesiones.ToDictionary(s => s.Id, s => s.Estado);
        Publicar(nuevas);

        if (primeraLectura)
        {
            primeraLectura = false;
            enMarcha.Clear();
            posibleFin.Clear();
            enMarcha.UnionWith(nuevas.Where(s => s.Estado != EstadoAgente.Libre).Select(s => s.Id));
            return;
        }
        foreach (var s in nuevas)
        {
            if (s.Estado != EstadoAgente.Libre)
            {
                enMarcha.Add(s.Id);
                posibleFin.Remove(s.Id);
                if (s.Estado == EstadoAgente.Esperando && (!anteriores.TryGetValue(s.Id, out var antes) || antes != EstadoAgente.Esperando))
                    Esperando?.Invoke(s);
            }
            else if (enMarcha.Contains(s.Id))
            {
                // Se confirma en la segunda lectura para no avisar por un parpadeo entre dos turnos.
                if (posibleFin.Remove(s.Id)) { enMarcha.Remove(s.Id); Terminado?.Invoke(s); }
                else posibleFin.Add(s.Id);
            }
        }
        var vivas = nuevas.Select(s => s.Id).ToHashSet();
        enMarcha.IntersectWith(vivas);
        posibleFin.IntersectWith(vivas);
    }

    private void Publicar(List<SesionAgente> nuevas)
    {
        sesiones = nuevas;
        for (var i = 0; i < nuevas.Count; i++)
        {
            var actual = -1;
            for (var j = i; j < Filas.Count; j++) if (Filas[j].Id == nuevas[i].Id) { actual = j; break; }
            if (actual < 0) Filas.Insert(i, new FilaAgente(nuevas[i]));
            else
            {
                if (actual != i) Filas.Move(actual, i);
                Filas[i].Actualizar(nuevas[i]);
            }
        }
        while (Filas.Count > nuevas.Count) Filas.RemoveAt(Filas.Count - 1);
        Desplegar();
        Avisar(nameof(Resumen), nameof(Vacio), nameof(TextoAnillo), nameof(ColorAnillo), nameof(TokensEnCurso));
    }
}
