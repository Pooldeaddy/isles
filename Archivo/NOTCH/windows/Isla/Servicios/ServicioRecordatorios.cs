// Recordatorios locales (Windows no tiene un almacén de recordatorios del sistema).
// Entiende lenguaje natural sencillo: «Llamar a Ana a las 17:30», «Sacar la ropa en 20 min»,
// «Pagar el seguro mañana». Fase 2: sincronizar con Microsoft To Do vía Microsoft Graph.
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;
using Isla.Nucleo;

namespace Isla.Servicios;

public sealed class Recordatorio : Observable
{
    private bool hecho;
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Titulo { get; set; } = "";
    public DateTime? Vence { get; set; }
    public bool Avisado { get; set; }
    public bool Hecho { get => hecho; set => Asignar(ref hecho, value); }

    public bool Vencido => Vence is { } v && v < DateTime.Now;
    public string TextoVence => Vence switch
    {
        null => "",
        { } v when v.Date == DateTime.Today => $"Hoy, {Formato.Hora(v)}",
        { } v when v.Date == DateTime.Today.AddDays(1) => $"Mañana, {Formato.Hora(v)}",
        { } v => v.ToString("d MMM, HH:mm", Formato.Es)
    };
}

public sealed partial class ServicioRecordatorios : Observable
{
    private static string Archivo => Path.Combine(Ajustes.Carpeta, "recordatorios.json");

    public ObservableCollection<Recordatorio> Pendientes { get; } = [];
    public IEnumerable<Recordatorio> Primeros => Pendientes.Take(2);
    public bool Vacio => Pendientes.Count == 0;

    public ServicioRecordatorios()
    {
        try
        {
            if (File.Exists(Archivo))
                foreach (var r in JsonSerializer.Deserialize<List<Recordatorio>>(File.ReadAllText(Archivo)) ?? [])
                    if (!r.Hecho) Pendientes.Add(r);
        }
        catch { /* empezamos vacíos */ }
        Pendientes.CollectionChanged += (_, _) => Avisar(nameof(Primeros), nameof(Vacio));
    }

    public void Crear(string texto)
    {
        var (titulo, vence) = Interpretar(texto.Trim());
        if (titulo.Length == 0) return;
        var nuevo = new Recordatorio { Titulo = titulo, Vence = vence };
        var indice = Pendientes.TakeWhile(r => r.Vence is { } v && (vence is null || v <= vence)).Count();
        Pendientes.Insert(indice, nuevo);
        Guardar();
    }

    public void Completar(Recordatorio r)
    {
        r.Hecho = true;
        Pendientes.Remove(r);
        Guardar();
    }

    /// Recordatorios que acaban de vencer y aún no se han avisado.
    public List<Recordatorio> RecogerVencidos()
    {
        var lista = Pendientes.Where(r => r.Vencido && !r.Avisado).ToList();
        foreach (var r in lista) r.Avisado = true;
        if (lista.Count > 0) Guardar();
        return lista;
    }

    private void Guardar()
    {
        Directory.CreateDirectory(Ajustes.Carpeta);
        File.WriteAllText(Archivo, JsonSerializer.Serialize(Pendientes.ToList()));
    }

    // MARK: lenguaje natural

    [GeneratedRegex(@"\s+en\s+(\d+)\s*(min|minutos?|h|horas?)\b", RegexOptions.IgnoreCase)]
    private static partial Regex PatronDentroDe();
    [GeneratedRegex(@"\s+(mañana\s+)?a\s+las?\s+(\d{1,2})(?:[:.](\d{2}))?\b", RegexOptions.IgnoreCase)]
    private static partial Regex PatronALas();
    [GeneratedRegex(@"\s+mañana\b", RegexOptions.IgnoreCase)]
    private static partial Regex PatronManana();

    public static (string titulo, DateTime? vence) Interpretar(string texto)
    {
        var m = PatronDentroDe().Match(texto);
        if (m.Success)
        {
            var n = int.Parse(m.Groups[1].Value);
            var horas = m.Groups[2].Value.StartsWith("h", StringComparison.OrdinalIgnoreCase);
            return (texto.Remove(m.Index, m.Length).Trim(), DateTime.Now.AddMinutes(horas ? n * 60 : n));
        }
        m = PatronALas().Match(texto);
        if (m.Success)
        {
            var h = int.Parse(m.Groups[2].Value);
            var min = m.Groups[3].Success ? int.Parse(m.Groups[3].Value) : 0;
            if (h < 24 && min < 60)
            {
                var fecha = DateTime.Today.AddHours(h).AddMinutes(min);
                if (m.Groups[1].Success || fecha < DateTime.Now) fecha = fecha.AddDays(1);
                return (texto.Remove(m.Index, m.Length).Trim(), fecha);
            }
        }
        m = PatronManana().Match(texto);
        if (m.Success) return (texto.Remove(m.Index, m.Length).Trim(), DateTime.Today.AddDays(1).AddHours(9));
        return (texto, null);
    }
}
