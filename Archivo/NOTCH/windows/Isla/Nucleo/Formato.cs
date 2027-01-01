// Formatos de fecha, hora y duración en español.
using System;
using System.Globalization;

namespace Isla.Nucleo;

public static class Formato
{
    public static readonly CultureInfo Es = new("es-ES");

    /// «1:05:09», «24:59», «0:07»
    public static string Duracion(double segundos)
    {
        var s = (int)Math.Ceiling(Math.Max(0, segundos));
        int h = s / 3600, m = s % 3600 / 60, seg = s % 60;
        return h > 0 ? $"{h}:{m:00}:{seg:00}" : $"{m}:{seg:00}";
    }

    /// «950», «12,4k», «1,2 M»
    public static string Tokens(long n)
    {
        static string F(double v, string sufijo) => v.ToString(v < 100 ? "0.#" : "0", Es) + sufijo;
        return n < 1000 ? n.ToString(Es) : n < 999_500 ? F(n / 1000.0, "k") : F(n / 1_000_000.0, " M");
    }

    public static string Hora(DateTime fecha) => fecha.ToString("HH:mm", Es);

    /// «Sábado, 19 de diciembre»
    public static string Dia(DateTime fecha)
    {
        var texto = fecha.ToString("dddd, d 'de' MMMM", Es);
        return char.ToUpper(texto[0], Es) + texto[1..];
    }

    /// «ahora», «en 5 min», «en 1 h 20 min», «hace 3 min»
    public static string Relativo(DateTime hasta)
    {
        var minutos = (int)Math.Round((hasta - DateTime.Now).TotalMinutes);
        if (minutos == 0) return "ahora";
        if (minutos < 0) return $"hace {-minutos} min";
        if (minutos < 60) return $"en {minutos} min";
        int h = minutos / 60, m = minutos % 60;
        return m == 0 ? $"en {h} h" : $"en {h} h {m} min";
    }
}
