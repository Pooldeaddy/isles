// Arranque: cultura española, ventana de la isla e icono en la bandeja del sistema.
using System;
using System.Globalization;
using System.Threading;
using System.Windows;
using System.Windows.Markup;
using Isla.Nucleo;
using Isla.Vistas;
using Formularios = System.Windows.Forms;

namespace Isla;

public partial class App : Application
{
    private Formularios.NotifyIcon? icono;
    private ModeloIsla? modelo;
    private VentanaAjustes? ajustes;
    private Mutex? unicaInstancia;

    private void AlIniciar(object sender, StartupEventArgs e)
    {
        unicaInstancia = new Mutex(true, "Isla.InstanciaUnica", out var esPrimera);
        if (!esPrimera) { Shutdown(); return; }

        var es = new CultureInfo("es-ES");
        CultureInfo.DefaultThreadCurrentCulture = es;
        CultureInfo.DefaultThreadCurrentUICulture = es;
        Thread.CurrentThread.CurrentCulture = es;
        Thread.CurrentThread.CurrentUICulture = es;
        FrameworkElement.LanguageProperty.OverrideMetadata(typeof(FrameworkElement),
            new FrameworkPropertyMetadata(XmlLanguage.GetLanguage(es.IetfLanguageTag)));

        modelo = new ModeloIsla();
        modelo.AbrirAjustes += MostrarAjustes;
        new VentanaIsla(modelo).Show();
        modelo.Iniciar();

        var menu = new Formularios.ContextMenuStrip();
        menu.Items.Add("Abrir la isla", null, (_, _) => modelo.Expandir());
        menu.Items.Add("Ajustes…", null, (_, _) => MostrarAjustes());
        menu.Items.Add(new Formularios.ToolStripSeparator());
        menu.Items.Add("Salir de Isla", null, (_, _) => Shutdown());

        icono = new Formularios.NotifyIcon
        {
            Icon = (Environment.ProcessPath is { } exe ? System.Drawing.Icon.ExtractAssociatedIcon(exe) : null)
                   ?? System.Drawing.SystemIcons.Application,
            Text = "Isla",
            Visible = true,
            ContextMenuStrip = menu
        };
        icono.MouseClick += (_, a) => { if (a.Button == Formularios.MouseButtons.Left) modelo.Expandir(); };
    }

    private void MostrarAjustes()
    {
        if (ajustes is null)
        {
            ajustes = new VentanaAjustes();
            ajustes.Closed += (_, _) => ajustes = null;
        }
        ajustes.Show();
        ajustes.Activate();
    }

    private void AlSalir(object sender, ExitEventArgs e)
    {
        if (icono is not null) { icono.Visible = false; icono.Dispose(); }
        Ajustes.Actual.Guardar();
    }
}
