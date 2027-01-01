// Lee del disco qué están haciendo Claude Code y Codex. Todo es local: no se envía nada
// y no se guarda ni se muestra el texto de las conversaciones. Equivale a LectorAgentes.swift.
//
//  · Claude Code: ~/.claude/sessions/<pid>.json (estado) y ~/.claude/projects/<proyecto>/<sesión>.jsonl (tokens y tareas).
//  · Codex: ~/.codex/sessions/AAAA/MM/DD/rollout-*.jsonl (inicio y fin de turno, tokens y plan).
//
// Los registros pueden pesar cientos de megas: solo se lee el final y lo que se va añadiendo.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;

namespace Isla.Servicios;

public enum Agente { Claude, Codex }
public enum EstadoAgente { Esperando, Trabajando, Libre }   // en orden de importancia
public enum EstadoTarea { Pendiente, EnCurso, Hecha }

public sealed record TareaAgente(string Texto, EstadoTarea Estado);

public sealed record SesionAgente
{
    public required string Id { get; init; }
    public required Agente Agente { get; init; }
    public string Titulo { get; set; } = "";
    public string Proyecto { get; set; } = "";
    public string Modelo { get; set; } = "";
    public EstadoAgente Estado { get; set; } = EstadoAgente.Libre;
    public DateTime? InicioTurno { get; set; }              // UTC
    public DateTime UltimaActividad { get; set; }           // UTC
    /// Tokens que ocupa ahora la conversación en la memoria del modelo.
    public long TokensContexto { get; set; }
    /// Tokens generados en el turno actual (o en el último).
    public long TokensTurno { get; set; }
    /// El turno empezó antes de lo que se ha podido leer: el recuento es un mínimo.
    public bool RecuentoParcial { get; set; }
    public IReadOnlyList<TareaAgente> Tareas { get; set; } = [];
    /// El último turno acabó por sí solo (no porque el usuario lo detuviera).
    public bool AcaboBien { get; set; } = true;

    public string NombreAgente => Agente == Agente.Claude ? "Claude Code" : "Codex";
    public int TareasHechas => Tareas.Count(t => t.Estado == EstadoTarea.Hecha);
    public string? TareaActual => Tareas.FirstOrDefault(t => t.Estado == EstadoTarea.EnCurso)?.Texto;
}

/// Sigue un archivo que crece y devuelve solo las líneas nuevas completas.
public sealed class LectorCola(string ruta, long maximo)
{
    public string Ruta { get; } = ruta;
    /// false si se ha saltado el principio del archivo.
    public bool Completo { get; private set; } = true;
    private long posicion;
    private byte[] resto = [];
    private bool descartarPrimera;

    public List<ReadOnlyMemory<byte>> NuevasLineas()
    {
        var lineas = new List<ReadOnlyMemory<byte>>();
        try
        {
            using var f = new FileStream(Ruta, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var tamano = f.Length;
            if (tamano < posicion) { posicion = 0; resto = []; }      // archivo reescrito
            if (tamano == posicion) return lineas;
            if (tamano - posicion > maximo)
            {
                posicion = tamano - maximo;
                resto = [];
                descartarPrimera = true;
                Completo = false;
            }
            f.Position = posicion;
            var bloque = new byte[resto.Length + (tamano - posicion)];
            resto.CopyTo(bloque, 0);
            var leidos = f.ReadAtLeast(bloque.AsSpan(resto.Length), bloque.Length - resto.Length, throwOnEndOfStream: false);
            posicion += leidos;
            var total = resto.Length + leidos;

            var inicio = 0;
            while (inicio < total)
            {
                var n = bloque.AsSpan(inicio, total - inicio).IndexOf((byte)'\n');
                if (n < 0) break;
                if (descartarPrimera) descartarPrimera = false;
                else if (n > 0) lineas.Add(bloque.AsMemory(inicio, n));
                inicio += n + 1;
            }
            resto = bloque.AsSpan(inicio, total - inicio).ToArray();
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        return lineas;
    }
}

/// No es seguro entre hilos: ServicioAgentes garantiza una sola lectura a la vez.
public sealed class LectorAgentes
{
    private sealed class Seguimiento(LectorCola lector, SesionAgente sesion)
    {
        public readonly LectorCola Lector = lector;
        public readonly SesionAgente Sesion = sesion;
        public Dictionary<string, (DateTime Fecha, long Salida)> Mensajes = [];
        public DateTime? PrimeraFecha;
        public List<TareaAgente> Plan = [];
        public DateTime FechaPlan = DateTime.MinValue;
        public bool Estrenada;
        // Codex
        public long SalidaTotal, SalidaAlEmpezar;
        public bool Ignorar;
        public bool? TurnoAbierto;
    }

    private readonly string carpetaClaude, carpetaCodex;
    private readonly Dictionary<string, Seguimiento> seguimientos = [];
    private List<string> archivosCodex = [];
    private DateTime ultimaBusquedaCodex = DateTime.MinValue;

    public LectorAgentes(string? claude = null, string? codex = null)
    {
        var casa = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        carpetaClaude = claude ?? Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR") ?? Path.Combine(casa, ".claude");
        carpetaCodex = codex ?? Environment.GetEnvironmentVariable("CODEX_HOME") ?? Path.Combine(casa, ".codex");
    }

    public List<SesionAgente> Leer()
    {
        var sesiones = LeerClaude().Concat(LeerCodex()).ToList();
        var vigentes = sesiones.Select(s => s.Id).ToHashSet();
        foreach (var id in seguimientos.Where(p => !vigentes.Contains(p.Key) && !p.Value.Ignorar).Select(p => p.Key).ToList())
            seguimientos.Remove(id);
        return sesiones.OrderBy(s => s.Estado).ThenByDescending(s => s.UltimaActividad).ToList();
    }

    // ── Claude Code ──

    private IEnumerable<SesionAgente> LeerClaude()
    {
        var carpeta = Path.Combine(carpetaClaude, "sessions");
        if (!Directory.Exists(carpeta)) yield break;
        // Solo los .json de estado; en la misma carpeta hay claves que no se tocan.
        foreach (var archivo in Directory.GetFiles(carpeta, "*.json"))
        {
            SesionAgente? s = null;
            try { s = LeerSesionClaude(archivo); }
            catch (Exception e) when (e is IOException or JsonException or InvalidOperationException or UnauthorizedAccessException or FormatException) { }
            if (s is not null) yield return s;
        }
    }

    private SesionAgente? LeerSesionClaude(string archivo)
    {
        using var doc = JsonDocument.Parse(LeerCompartido(archivo));
        var o = doc.RootElement;
        if (Entero(o, "pid") is not { } pid || Texto(o, "sessionId") is not { } idSesion) return null;
        if (!ProcesoVivo((int)pid, FechaMs(o, "startedAt"))) return null;

        var id = "claude-" + idSesion;
        var estadoTexto = Texto(o, "status");
        var estado = estadoTexto switch
        {
            "busy" => EstadoAgente.Trabajando,
            "waiting" => EstadoAgente.Esperando,
            _ => EstadoAgente.Libre
        };
        var cambio = FechaMs(o, "statusUpdatedAt");

        if (!seguimientos.TryGetValue(id, out var s))
        {
            if (RegistroClaude(idSesion) is not { } ruta) return null;      // sesión sin estrenar
            s = new Seguimiento(new LectorCola(ruta, estado == EstadoAgente.Libre ? 2 << 20 : 24 << 20),
                                new SesionAgente { Id = id, Agente = Agente.Claude });
            seguimientos[id] = s;
            if (estado != EstadoAgente.Libre)
                // Ya estaba trabajando al abrir Isla: la mejor referencia es cuándo se le escribió.
                s.Sesion.InicioTurno = new[] { FechaMs(o, "promptedAt"), cambio }.Where(f => f is not null).Min();
        }

        foreach (var linea in s.Lector.NuevasLineas()) ProcesarClaude(linea, s);

        if (estadoTexto is null)
        {
            // Versiones antiguas no publican el estado: se deduce del registro.
            var reciente = DateTime.UtcNow - File.GetLastWriteTimeUtc(s.Lector.Ruta) < TimeSpan.FromMinutes(3);
            estado = !s.Sesion.AcaboBien && reciente ? EstadoAgente.Trabajando : EstadoAgente.Libre;
        }
        if (s.Sesion.Estado == EstadoAgente.Libre && estado != EstadoAgente.Libre && (s.Sesion.InicioTurno is null || s.Estrenada))
            s.Sesion.InicioTurno = cambio ?? DateTime.UtcNow;
        s.Estrenada = true;

        var proyecto = Path.GetFileName((Texto(o, "cwd") ?? "").TrimEnd('/', '\\'));
        s.Sesion.Proyecto = proyecto;
        s.Sesion.Titulo = Texto(o, "name") is { Length: > 0 } nombre ? nombre : proyecto;
        s.Sesion.Estado = estado;
        s.Sesion.UltimaActividad = cambio ?? FechaMs(o, "updatedAt") ?? DateTime.MinValue;

        // Tokens y tareas del turno en curso. Margen de 2 s: el estado puede publicarse algo después.
        var inicio = s.Sesion.InicioTurno?.AddSeconds(-2);
        if (inicio is { } desde)
        {
            foreach (var viejo in s.Mensajes.Where(m => m.Value.Fecha < desde).Select(m => m.Key).ToList()) s.Mensajes.Remove(viejo);
            s.Sesion.RecuentoParcial = !s.Lector.Completo && (s.PrimeraFecha ?? DateTime.MaxValue) > desde;
        }
        s.Sesion.TokensTurno = inicio is null ? 0 : s.Mensajes.Values.Sum(m => m.Salida);

        var tareas = s.FechaPlan >= (inicio ?? DateTime.MinValue) ? s.Plan.ToList() : [];
        if (tareas.Count == 0) tareas = TareasEnDisco(idSesion);
        if (estado == EstadoAgente.Libre && s.Sesion.AcaboBien && tareas.Count(t => t.Estado != EstadoTarea.Hecha) == 1)
        {
            // El último paso se da por hecho al terminar el turno.
            var i = tareas.FindIndex(t => t.Estado == EstadoTarea.EnCurso);
            if (i >= 0) tareas[i] = tareas[i] with { Estado = EstadoTarea.Hecha };
        }
        s.Sesion.Tareas = tareas;
        return s.Sesion with { };
    }

    private static void ProcesarClaude(ReadOnlyMemory<byte> linea, Seguimiento s)
    {
        if (linea.Span.IndexOf("\"type\":\"assistant\""u8) < 0) return;
        using var doc = Analizar(linea);
        if (doc is null) return;
        var o = doc.RootElement;
        if (Texto(o, "type") != "assistant" || Objeto(o, "message") is not { } m) return;
        if (o.TryGetProperty("isSidechain", out var lateral) && lateral.ValueKind == JsonValueKind.True) return;

        var fecha = FechaIso(o) ?? DateTime.UtcNow;
        s.PrimeraFecha ??= fecha;
        if (Texto(m, "model") is not { } modelo || modelo == "<synthetic>") return;
        s.Sesion.Modelo = NombreModelo(modelo);
        s.Sesion.AcaboBien = Texto(m, "stop_reason") == "end_turn";

        if (Objeto(m, "usage") is { } uso && Texto(m, "id") is { } id)
        {
            long N(string clave) => Entero(uso, clave) ?? 0;
            s.Sesion.TokensContexto = N("input_tokens") + N("cache_read_input_tokens") + N("cache_creation_input_tokens") + N("output_tokens");
            // Un mismo mensaje ocupa varias líneas y repite su consumo: se cuenta una sola vez.
            s.Mensajes[id] = (fecha, Math.Max(N("output_tokens"), s.Mensajes.TryGetValue(id, out var previo) ? previo.Salida : 0));
        }
        if (!m.TryGetProperty("content", out var contenido) || contenido.ValueKind != JsonValueKind.Array) return;
        foreach (var bloque in contenido.EnumerateArray())
        {
            if (Texto(bloque, "type") != "tool_use" || Texto(bloque, "name") is not { } nombre || Objeto(bloque, "input") is not { } entrada) continue;
            if (nombre == "TodoWrite" && Lista(entrada, "todos") is { } todos)
            {
                s.Plan = LeerTareas(todos, "content");
                s.FechaPlan = fecha;
            }
            else if (nombre.EndsWith("__update_plan", StringComparison.Ordinal))
            {
                if (Lista(entrada, "items") is { } items) s.Plan = LeerTareas(items, "content");
                else Avanzar(s.Plan, entrada);
                s.FechaPlan = fecha;
            }
        }
    }

    /// Órdenes cortas del plan: «advance», o «done»/«start» con posiciones que empiezan en 1.
    private static void Avanzar(List<TareaAgente> plan, JsonElement entrada)
    {
        void Marcar(int i, EstadoTarea estado) { if (i >= 0 && i < plan.Count) plan[i] = plan[i] with { Estado = estado }; }
        if (entrada.TryGetProperty("advance", out var a) && a.ValueKind == JsonValueKind.True)
        {
            Marcar(plan.FindIndex(t => t.Estado == EstadoTarea.EnCurso), EstadoTarea.Hecha);
            Marcar(plan.FindIndex(t => t.Estado == EstadoTarea.Pendiente), EstadoTarea.EnCurso);
        }
        if (Lista(entrada, "done") is { } hechas)
            foreach (var n in hechas.EnumerateArray())
                if (n.TryGetInt32(out var i)) Marcar(i - 1, EstadoTarea.Hecha);
        if (Entero(entrada, "start") is { } inicio) Marcar((int)inicio - 1, EstadoTarea.EnCurso);
    }

    private static List<TareaAgente> LeerTareas(JsonElement lista, string clave) =>
        lista.EnumerateArray().Where(t => Texto(t, clave) is not null)
            .Select(t => new TareaAgente(Texto(t, clave)!, LeerEstado(Texto(t, "status")))).ToList();

    private static EstadoTarea LeerEstado(string? valor) => valor switch
    {
        "completed" => EstadoTarea.Hecha,
        "in_progress" => EstadoTarea.EnCurso,
        _ => EstadoTarea.Pendiente
    };

    /// La versión de terminal guarda sus tareas en ~/.claude/tasks/<sesión>/<n>.json.
    private List<TareaAgente> TareasEnDisco(string idSesion)
    {
        var carpeta = Path.Combine(carpetaClaude, "tasks", idSesion);
        var tareas = new List<TareaAgente>();
        if (!Directory.Exists(carpeta)) return tareas;
        foreach (var archivo in Directory.GetFiles(carpeta, "*.json")
                     .OrderBy(a => int.TryParse(Path.GetFileNameWithoutExtension(a), out var n) ? n : int.MaxValue))
        {
            using var doc = JsonDocument.Parse(LeerCompartido(archivo));
            if (Texto(doc.RootElement, "subject") is { } texto && Texto(doc.RootElement, "status") is var estado && estado != "deleted")
                tareas.Add(new TareaAgente(texto, LeerEstado(estado)));
        }
        return tareas;
    }

    private string? RegistroClaude(string idSesion)
    {
        var proyectos = Path.Combine(carpetaClaude, "projects");
        if (!Directory.Exists(proyectos)) return null;
        return Directory.GetDirectories(proyectos).Select(c => Path.Combine(c, idSesion + ".jsonl"))
            .Where(File.Exists).OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
    }

    // ── Codex ──

    private IEnumerable<SesionAgente> LeerCodex()
    {
        // Buscar archivos es lo más caro: cada 10 s basta.
        if (DateTime.UtcNow - ultimaBusquedaCodex > TimeSpan.FromSeconds(10))
        {
            ultimaBusquedaCodex = DateTime.UtcNow;
            var raiz = new DirectoryInfo(Path.Combine(carpetaCodex, "sessions"));
            var limite = DateTime.UtcNow.AddHours(-12);
            try
            {
                archivosCodex = raiz.Exists
                    ? raiz.EnumerateFiles("rollout-*.jsonl", SearchOption.AllDirectories)
                        .Where(f => f.LastWriteTimeUtc > limite).OrderByDescending(f => f.LastWriteTimeUtc)
                        .Take(12).Select(f => f.FullName).ToList()
                    : [];
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
        foreach (var archivo in archivosCodex)
        {
            SesionAgente? s = null;
            try { s = LeerSesionCodex(archivo); }
            catch (Exception e) when (e is IOException or JsonException or InvalidOperationException or UnauthorizedAccessException) { }
            if (s is not null) yield return s;
        }
    }

    private SesionAgente? LeerSesionCodex(string archivo)
    {
        var id = "codex-" + Path.GetFileNameWithoutExtension(archivo);
        if (!seguimientos.TryGetValue(id, out var s))
        {
            s = new Seguimiento(new LectorCola(archivo, 16 << 20), new SesionAgente { Id = id, Agente = Agente.Codex, Titulo = "Codex" });
            LeerCabeceraCodex(archivo, s);
            seguimientos[id] = s;
        }
        if (s.Ignorar) return null;
        foreach (var linea in s.Lector.NuevasLineas()) ProcesarCodex(linea, s);

        var modificado = File.GetLastWriteTimeUtc(archivo);
        s.Sesion.UltimaActividad = modificado;
        // Codex no publica si sigue abierto: tras 30 min sin escribir se da por parado.
        var activo = (s.TurnoAbierto ?? !s.Lector.Completo) && DateTime.UtcNow - modificado < TimeSpan.FromMinutes(30);
        s.Sesion.Estado = activo ? EstadoAgente.Trabajando : EstadoAgente.Libre;
        if (!activo && s.TurnoAbierto == true) s.Sesion.AcaboBien = false;
        s.Sesion.RecuentoParcial = s.TurnoAbierto is null;
        s.Sesion.TokensTurno = Math.Max(0, s.SalidaTotal - s.SalidaAlEmpezar);
        s.Sesion.Tareas = s.Plan.ToList();
        return s.Sesion with { };
    }

    private static void LeerCabeceraCodex(string archivo, Seguimiento s)
    {
        using var f = new FileStream(archivo, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var lector = new StreamReader(f, Encoding.UTF8);
        if (lector.ReadLine() is not { } primera) return;
        using var doc = Analizar(Encoding.UTF8.GetBytes(primera));
        if (doc is null || Texto(doc.RootElement, "type") != "session_meta" || Objeto(doc.RootElement, "payload") is not { } meta) return;
        if (Texto(meta, "cwd") is { Length: > 0 } cwd)
            s.Sesion.Titulo = s.Sesion.Proyecto = cwd.TrimEnd('/', '\\').Split('/', '\\')[^1];
        // Los subagentes llevan su origen como objeto; solo interesan las sesiones principales.
        s.Ignorar = Objeto(meta, "source") is not null;
    }

    private static readonly byte[][] MarcasCodex = new[] { "task_started", "turn_started", "task_complete", "turn_complete",
        "turn_aborted", "token_count", "turn_context", "update_plan" }.Select(m => Encoding.UTF8.GetBytes($"\"{m}\"")).ToArray();

    private static void ProcesarCodex(ReadOnlyMemory<byte> linea, Seguimiento s)
    {
        if (!MarcasCodex.Any(m => linea.Span.IndexOf(m) >= 0)) return;
        using var doc = Analizar(linea);
        if (doc is null || Objeto(doc.RootElement, "payload") is not { } p) return;
        var fecha = FechaIso(doc.RootElement) ?? DateTime.UtcNow;
        switch (Texto(doc.RootElement, "type"), Texto(p, "type"))
        {
            case ("event_msg", "task_started" or "turn_started"):
                s.TurnoAbierto = true;
                s.Sesion.InicioTurno = fecha;
                s.SalidaAlEmpezar = s.SalidaTotal;
                s.Plan = [];
                break;
            case ("event_msg", "task_complete" or "turn_complete"):
                s.TurnoAbierto = false;
                s.Sesion.AcaboBien = Objeto(p, "error") is null;
                break;
            case ("event_msg", "turn_aborted"):
                s.TurnoAbierto = false;
                s.Sesion.AcaboBien = false;
                break;
            case ("event_msg", "token_count"):
                if (Objeto(p, "info") is not { } info) break;
                if (Objeto(info, "total_token_usage") is { } total)
                {
                    var salida = Entero(total, "output_tokens") ?? 0;
                    if (s.SalidaTotal == 0 && !s.Lector.Completo) s.SalidaAlEmpezar = salida;
                    s.SalidaTotal = salida;
                }
                if (Objeto(info, "last_token_usage") is { } ultimo)
                    s.Sesion.TokensContexto = Entero(ultimo, "total_tokens") ?? s.Sesion.TokensContexto;
                break;
            case ("turn_context", _):
                if (Texto(p, "model") is { } modelo) s.Sesion.Modelo = modelo;
                break;
            case ("response_item", "function_call"):
                if (Texto(p, "name") != "update_plan" || Texto(p, "arguments") is not { } args) break;
                using (var plan = Analizar(Encoding.UTF8.GetBytes(args)))
                    if (plan is not null && Lista(plan.RootElement, "plan") is { } pasos) s.Plan = LeerTareas(pasos, "step");
                break;
        }
    }

    // ── Utilidades ──

    /// «claude-opus-5-6» → «Opus 5.6»
    private static string NombreModelo(string id)
    {
        var partes = id.Replace("claude-", "").Split('-');
        var nombre = partes.FirstOrDefault(p => !int.TryParse(p, out _)) ?? id;
        var numeros = string.Join('.', partes.Where(p => p.Length < 4 && int.TryParse(p, out _)));
        return $"{char.ToUpperInvariant(nombre[0])}{nombre[1..]} {numeros}".Trim();
    }

    private static byte[] LeerCompartido(string archivo)
    {
        using var f = new FileStream(archivo, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var m = new MemoryStream();
        f.CopyTo(m);
        return m.ToArray();
    }

    private static JsonDocument? Analizar(ReadOnlyMemory<byte> datos)
    {
        try
        {
            var doc = JsonDocument.Parse(datos);
            if (doc.RootElement.ValueKind == JsonValueKind.Object) return doc;
            doc.Dispose();
        }
        catch (JsonException) { }
        return null;
    }

    private static JsonElement? Hijo(JsonElement o, string clave, JsonValueKind tipo) =>
        o.ValueKind == JsonValueKind.Object && o.TryGetProperty(clave, out var v) && v.ValueKind == tipo ? v : null;
    private static JsonElement? Objeto(JsonElement o, string clave) => Hijo(o, clave, JsonValueKind.Object);
    private static JsonElement? Lista(JsonElement o, string clave) => Hijo(o, clave, JsonValueKind.Array);
    private static string? Texto(JsonElement o, string clave) => Hijo(o, clave, JsonValueKind.String)?.GetString();
    private static long? Entero(JsonElement o, string clave) =>
        Hijo(o, clave, JsonValueKind.Number) is { } v && v.TryGetInt64(out var n) ? n : null;
    private static DateTime? FechaMs(JsonElement o, string clave) =>
        Entero(o, clave) is { } ms ? DateTimeOffset.FromUnixTimeMilliseconds(ms).UtcDateTime : null;
    private static DateTime? FechaIso(JsonElement o) =>
        DateTime.TryParse(Texto(o, "timestamp"), CultureInfo.InvariantCulture,
            DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var f) ? f : null;

    /// Comprueba que el proceso existe y que no es otro que ha heredado el mismo número.
    private static bool ProcesoVivo(int pid, DateTime? desde)
    {
        try
        {
            using var p = Process.GetProcessById(pid);
            return desde is not { } inicio || p.StartTime.ToUniversalTime() <= inicio.AddSeconds(5);
        }
        catch (ArgumentException) { return false; }             // ya no existe
        catch (InvalidOperationException) { return false; }     // acaba de cerrarse
        catch (System.ComponentModel.Win32Exception) { return true; }   // existe, pero no deja consultarlo
    }
}
