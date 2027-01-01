// Ventana de ajustes: edita Ajustes.Actual y lo guarda en disco.
using System;
using System.Windows;
using System.Windows.Controls;
using Isla.Nucleo;

namespace Isla.Vistas;

public partial class VentanaAjustes : Window
{
    public VentanaAjustes()
    {
        InitializeComponent();
        DataContext = Ajustes.Actual;
        CasillaInicio.IsChecked = Ajustes.IniciarConWindows;
    }

    // La isla se mueve al momento mientras se arrastran los controles.
    private void AlMoverPosicion(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (!IsLoaded) return;
        Ajustes.Actual.SeparacionBorde = ControlSeparacion.Value;
        Ajustes.Actual.PosicionHorizontal = Math.Abs(ControlHorizontal.Value) < 0.04 ? 0 : ControlHorizontal.Value;
        Ajustes.AvisarPosicion();
    }

    private void AlRestablecerPosicion(object sender, RoutedEventArgs e)
    {
        ControlSeparacion.Value = 4;
        ControlHorizontal.Value = 0;
    }

    private void AlGuardar(object sender, RoutedEventArgs e)
    {
        Ajustes.IniciarConWindows = CasillaInicio.IsChecked == true;
        Ajustes.Actual.Guardar();
        Close();
    }
}
