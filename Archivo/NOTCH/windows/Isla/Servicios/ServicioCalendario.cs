// Calendario de Windows (Outlook, cuentas de Microsoft/Google añadidas a Windows) vía AppointmentStore.
// IMPORTANTE: esta API exige identidad de paquete (MSIX) con la capacidad «appointments».
// Sin empaquetar, el servicio queda desactivado y la isla lo explica.
using System;
using System.Collections.ObjectModel;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Threading;
using Isla.Nucleo;
using Windows.ApplicationModel.Appointments;

namespace Isla.Servicios;

public sealed class EventoCalendario
{
    public required string Id { get; init; }
    public required string Titulo { get; init; }
    public DateTime Inicio { get; init; }
    public DateTime Fin { get; init; }
    public bool TodoElDia { get; init; }
    public Uri? EnlaceReunion { get; init; }

    public bool TieneEnlace => EnlaceReunion is not null;
    public bool EsHoy => Inicio.Date <= DateTime.Today;

    public string Horario => TodoElDia
        ? "Todo el día"
        : $"{Formato.Hora(Inicio)} – {Formato.Hora(Fin)} · {(Inicio > DateTime.Now ? Formato.Relativo(Inicio) : "ahora")}";
}

public sealed class ServicioCalendario : Observable
{
    private AppointmentStore? almacen;
    private readonly DispatcherTimer reloj = new() { Interval = TimeSpan.FromMinutes(1) };
    private bool disponible;
    private string motivo = "Cargando calendario…";

    public ObservableCollection<EventoCalendario> Eventos { get; } = [];
    public bool Disponible { get => disponible; private set => Asignar(ref disponible, value); }
    public string Motivo { get => motivo; private set => Asignar(ref motivo, value); }

    public EventoCalendario? ProximoEvento => Eventos.FirstOrDefault(e => !e.TodoElDia);
    public string DiaDeHoy => Formato.Dia(DateTime.Today);

    private static readonly string[] Dominios =
        ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com", "meet.jit.si"];

    public async Task IniciarAsync()
    {
        try
        {
            almacen = await AppointmentManager.RequestStoreAsync(AppointmentStoreAccessType.AllCalendarsReadOnly);
            Disponible = almacen is not null;
            reloj.Tick += async (_, _) => await RecargarAsync();
            reloj.Start();
            await RecargarAsync();
        }
        catch
        {
            Disponible = false;
            Motivo = "Para leer el calendario, instala Isla empaquetada (MSIX).";
        }
    }

    public async Task RecargarAsync()
    {
        if (almacen is null) return;
        var opciones = new FindAppointmentsOptions { MaxCount = 40 };
        foreach (var p in new[] { AppointmentProperties.Subject, AppointmentProperties.StartTime, AppointmentProperties.Duration,
                                  AppointmentProperties.AllDay, AppointmentProperties.Location, AppointmentProperties.Details,
                                  AppointmentProperties.OnlineMeetingLink })
            opciones.FetchProperties.Add(p);

        var citas = await almacen.FindAppointmentsAsync(DateTime.Today, TimeSpan.FromDays(2), opciones);
        var ahora = DateTime.Now;
        var lista = citas
            .Select(c => new EventoCalendario
            {
                Id = c.LocalId,
                Titulo = string.IsNullOrWhiteSpace(c.Subject) ? "Sin título" : c.Subject,
                Inicio = c.StartTime.LocalDateTime,
                Fin = c.StartTime.LocalDateTime + c.Duration,
                TodoElDia = c.AllDay,
                EnlaceReunion = BuscarEnlace(c.OnlineMeetingLink, c.Location, c.Details)
            })
            .Where(e => e.Fin > ahora)
            .OrderBy(e => e.Inicio)
            .ToList();

        Eventos.Clear();
        foreach (var e in lista) Eventos.Add(e);
        Motivo = lista.Count == 0 ? "No hay eventos próximos" : "";
        Avisar(nameof(ProximoEvento), nameof(DiaDeHoy));
    }

    /// Evento que empieza en los próximos `minutos` o que empezó hace menos de 5 minutos.
    public EventoCalendario? EventoInminente(int minutos)
    {
        var ahora = DateTime.Now;
        return Eventos.FirstOrDefault(e => !e.TodoElDia
            && (e.Inicio - ahora).TotalMinutes <= minutos
            && (ahora - e.Inicio).TotalMinutes < 5);
    }

    private static Uri? BuscarEnlace(params string?[] textos)
    {
        foreach (var texto in textos)
        {
            if (string.IsNullOrEmpty(texto)) continue;
            foreach (Match m in Regex.Matches(texto, @"https?://[^\s""<>]+"))
                if (Dominios.Any(d => m.Value.Contains(d, StringComparison.OrdinalIgnoreCase))
                    && Uri.TryCreate(m.Value, UriKind.Absolute, out var url))
                    return url;
        }
        return null;
    }
}
