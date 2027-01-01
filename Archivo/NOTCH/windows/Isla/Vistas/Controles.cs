// Forma de la isla, ecualizador animado y convertidores para el XAML.
using System;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;

namespace Isla.Vistas;

/// Píldora flotante con esquinas redondeadas (estilo Dynamic Island). Radio animable.
public sealed class FormaIsla : FrameworkElement
{
    public static readonly DependencyProperty RadioProperty = DependencyProperty.Register(
        nameof(Radio), typeof(double), typeof(FormaIsla), new FrameworkPropertyMetadata(17.0, FrameworkPropertyMetadataOptions.AffectsRender));
    public static readonly DependencyProperty RellenoProperty = DependencyProperty.Register(
        nameof(Relleno), typeof(Brush), typeof(FormaIsla), new FrameworkPropertyMetadata(Brushes.Black, FrameworkPropertyMetadataOptions.AffectsRender));
    public static readonly DependencyProperty BordeProperty = DependencyProperty.Register(
        nameof(Borde), typeof(Brush), typeof(FormaIsla), new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));

    public double Radio { get => (double)GetValue(RadioProperty); set => SetValue(RadioProperty, value); }
    public Brush Relleno { get => (Brush)GetValue(RellenoProperty); set => SetValue(RellenoProperty, value); }
    /// Borde discontinuo (al arrastrar archivos encima). Sin él se dibuja un filo sutil.
    public Brush? Borde { get => (Brush?)GetValue(BordeProperty); set => SetValue(BordeProperty, value); }

    private static readonly Pen Filo = CrearFilo();
    private static Pen CrearFilo()
    {
        var p = new Pen(new SolidColorBrush(Color.FromArgb(0x17, 0xFF, 0xFF, 0xFF)), 1);
        p.Freeze();
        return p;
    }

    protected override void OnRender(DrawingContext dc)
    {
        var lapiz = Borde is null ? Filo : new Pen(Borde, 1.5) { DashStyle = DashStyles.Dash };
        dc.DrawGeometry(Relleno, lapiz, Crear(ActualWidth, ActualHeight, Radio));
    }

    public static Geometry Crear(double ancho, double alto, double radio)
    {
        var r = Math.Min(radio, alto / 2);
        var g = new RectangleGeometry(new Rect(0, 0, Math.Max(ancho, 0), Math.Max(alto, 0)), r, r);
        g.Freeze();
        return g;
    }
}

/// Cuatro barras que «bailan» mientras suena música.
public sealed class Ecualizador : StackPanel
{
    public static readonly DependencyProperty ActivoProperty = DependencyProperty.Register(
        nameof(Activo), typeof(bool), typeof(Ecualizador), new PropertyMetadata(false, (d, _) => ((Ecualizador)d).Actualizar()));
    public static readonly DependencyProperty ColorProperty = DependencyProperty.Register(
        nameof(Color), typeof(Brush), typeof(Ecualizador), new PropertyMetadata(Brushes.HotPink));

    public bool Activo { get => (bool)GetValue(ActivoProperty); set => SetValue(ActivoProperty, value); }
    public Brush Color { get => (Brush)GetValue(ColorProperty); set => SetValue(ColorProperty, value); }

    private readonly ScaleTransform[] escalas = new ScaleTransform[4];
    private static readonly double[] Duraciones = [0.42, 0.31, 0.5, 0.37];

    public Ecualizador()
    {
        Orientation = Orientation.Horizontal;
        VerticalAlignment = VerticalAlignment.Center;
        for (var i = 0; i < 4; i++)
        {
            escalas[i] = new ScaleTransform(1, 0.25);
            var barra = new Rectangle { Width = 3, Height = 14, RadiusX = 1.5, RadiusY = 1.5, Margin = new Thickness(1, 0, 1, 0),
                                        RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = escalas[i] };
            barra.SetBinding(Shape.FillProperty, new Binding(nameof(Color)) { Source = this });
            Children.Add(barra);
        }
        Loaded += (_, _) => Actualizar();
    }

    private void Actualizar()
    {
        for (var i = 0; i < escalas.Length; i++)
        {
            if (Activo)
            {
                var anim = new DoubleAnimation(0.25, 1, TimeSpan.FromSeconds(Duraciones[i]))
                {
                    AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever,
                    EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut }, BeginTime = TimeSpan.FromSeconds(i * 0.07)
                };
                escalas[i].BeginAnimation(ScaleTransform.ScaleYProperty, anim);
            }
            else escalas[i].BeginAnimation(ScaleTransform.ScaleYProperty, null);
        }
    }
}

/// Anillo que gira mientras un agente trabaja.
public sealed class AnilloGiratorio : FrameworkElement
{
    public static readonly DependencyProperty ColorProperty = DependencyProperty.Register(
        nameof(Color), typeof(Brush), typeof(AnilloGiratorio), new FrameworkPropertyMetadata(Brushes.White, FrameworkPropertyMetadataOptions.AffectsRender));
    public Brush Color { get => (Brush)GetValue(ColorProperty); set => SetValue(ColorProperty, value); }

    private readonly RotateTransform giro = new();

    public AnilloGiratorio()
    {
        RenderTransformOrigin = new Point(0.5, 0.5);
        RenderTransform = giro;
        // Solo gira mientras se ve, para no gastar CPU en segundo plano.
        IsVisibleChanged += (_, _) => giro.BeginAnimation(RotateTransform.AngleProperty,
            IsVisible ? new DoubleAnimation(0, 360, TimeSpan.FromSeconds(1.2)) { RepeatBehavior = RepeatBehavior.Forever } : null);
    }

    protected override void OnRender(DrawingContext dc)
    {
        var centro = new Point(ActualWidth / 2, ActualHeight / 2);
        var r = Math.Max(0, Math.Min(ActualWidth, ActualHeight) / 2 - 1.5);
        dc.PushOpacity(0.25);
        dc.DrawEllipse(null, new Pen(Color, 2), centro, r, r);
        dc.Pop();
        var arco = new StreamGeometry();
        using (var c = arco.Open())
        {
            c.BeginFigure(new Point(centro.X, centro.Y - r), false, false);
            const double angulo = 0.3 * 2 * Math.PI;
            c.ArcTo(new Point(centro.X + r * Math.Sin(angulo), centro.Y - r * Math.Cos(angulo)), new Size(r, r), 0, false,
                    SweepDirection.Clockwise, true, false);
        }
        dc.DrawGeometry(null, new Pen(Color, 2) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round }, arco);
    }
}

// ───────────── Convertidores ─────────────

/// Visible si el valor (enum, texto…) coincide con el parámetro. Admite «A|B» y «!A» (negación).
public sealed class IgualAVisible : IValueConverter
{
    public object Convert(object? v, Type t, object? p, CultureInfo c)
    {
        var texto = p?.ToString() ?? "";
        var negar = texto.StartsWith('!');
        var opciones = texto.TrimStart('!').Split('|');
        var coincide = Array.IndexOf(opciones, v?.ToString()) >= 0;
        return coincide ^ negar ? Visibility.Visible : Visibility.Collapsed;
    }
    public object ConvertBack(object? v, Type t, object? p, CultureInfo c) => Binding.DoNothing;
}

/// Para RadioButton ↔ enum: marcado si coincide; al marcar devuelve el valor del parámetro.
public sealed class IgualABool : IValueConverter
{
    public object Convert(object? v, Type t, object? p, CultureInfo c) => v?.ToString() == p?.ToString();
    public object ConvertBack(object? v, Type t, object? p, CultureInfo c) =>
        v is true && p is not null ? Enum.Parse(t, p.ToString()!) : Binding.DoNothing;
}

/// bool → Visibility. Parámetro «!» invierte.
public sealed class BoolAVisible : IValueConverter
{
    public object Convert(object? v, Type t, object? p, CultureInfo c) =>
        (v is true) ^ (p?.ToString() == "!") ? Visibility.Visible : Visibility.Collapsed;
    public object ConvertBack(object? v, Type t, object? p, CultureInfo c) => Binding.DoNothing;
}

/// null/vacío → Collapsed. Parámetro «!» invierte.
public sealed class NuloAVisible : IValueConverter
{
    public object Convert(object? v, Type t, object? p, CultureInfo c)
    {
        var hay = v is not null && v is not string { Length: 0 };
        return hay ^ (p?.ToString() == "!") ? Visibility.Visible : Visibility.Collapsed;
    }
    public object ConvertBack(object? v, Type t, object? p, CultureInfo c) => Binding.DoNothing;
}

/// Fracción (0–1) → StrokeDashArray de un anillo. Parámetro: circunferencia / grosor del trazo.
public sealed class FraccionAAnillo : IValueConverter
{
    public object Convert(object? v, Type t, object? p, CultureInfo c)
    {
        var total = double.Parse(p?.ToString() ?? "50", CultureInfo.InvariantCulture);
        var f = v is double d ? Math.Clamp(d, 0, 1) : 0;
        return new DoubleCollection { f * total, total * 2 };
    }
    public object ConvertBack(object? v, Type t, object? p, CultureInfo c) => Binding.DoNothing;
}
