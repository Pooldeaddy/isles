// Calcula el tamaño y la posición de la muesca física (o simula una en pantallas sin muesca).
import AppKit

struct GeometriaNotch: Equatable {
    var marcoPantalla: CGRect
    var tieneMuesca: Bool
    var anchoMuesca: CGFloat
    var altoMuesca: CGFloat
    /// Alto de la barra de menús (para colocar la isla flotante justo debajo).
    var altoBarraMenus: CGFloat = 24

    /// Cuánto agrandar la isla plegada. La que va pegada a una cámara de verdad no puede ser más baja: se vería la cámara.
    /// De ancho sí encoge: lo hacen los lados, no el hueco de la cámara.
    func escala(flotante: Bool) -> CGSize {
        let elegida = Ajuste.escalaNotch
        guard !flotante, tieneMuesca else { return elegida }
        return CGSize(width: elegida.width, height: max(1, elegida.height))
    }

    /// La pantalla donde está el cursor o, si se ha elegido «fija», la integrada con muesca o la principal.
    static func pantallaPreferida() -> NSScreen? {
        if Ajuste.bool(Ajuste.seguirCursor), let actual = pantallaDelCursor() { return actual }
        return NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    static func pantallaDelCursor() -> NSScreen? {
        let punto = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(punto, $0.frame, false) }
    }

    static func de(_ pantalla: NSScreen) -> GeometriaNotch {
        let marco = pantalla.frame
        let alto = pantalla.safeAreaInsets.top
        let barra = max(marco.maxY - pantalla.visibleFrame.maxY, alto, 24)
        if alto > 0,
           let izquierda = pantalla.auxiliaryTopLeftArea,
           let derecha = pantalla.auxiliaryTopRightArea {
            // El hueco entre las dos zonas auxiliares es exactamente la muesca.
            let ancho = marco.width - izquierda.width - derecha.width
            return GeometriaNotch(marcoPantalla: marco, tieneMuesca: true, anchoMuesca: ancho, altoMuesca: alto, altoBarraMenus: barra)
        }
        // Sin muesca: píldora simulada del alto de la barra de menús.
        return GeometriaNotch(marcoPantalla: marco, tieneMuesca: false, anchoMuesca: 180, altoMuesca: barra, altoBarraMenus: barra)
    }
}
