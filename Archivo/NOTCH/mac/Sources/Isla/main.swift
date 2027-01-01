// Punto de entrada de Isla: app sin icono en el Dock (agente) con un panel sobre la muesca.
import AppKit

MainActor.assumeIsolated {
    let aplicacion = NSApplication.shared
    let delegado = DelegadoApp()
    aplicacion.delegate = delegado
    aplicacion.setActivationPolicy(.accessory)
    withExtendedLifetime(delegado) {
        aplicacion.run()
    }
}
