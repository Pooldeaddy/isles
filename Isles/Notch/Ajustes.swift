// Ajustes del notch (UserDefaults). La ventana está en Settings/.
import Foundation

enum Ajuste {
    static let estiloIsla = "estiloIsla"                    // "flotante" | "muesca"
    static let ocultarEnReposo = "ocultarEnReposo"
    static let separacionBorde = "separacionBorde"          // puntos desde el borde superior
    static let anchoNotch = "anchoNotch"                    // 1 = el de fábrica
    static let altoNotch = "altoNotch"
    static let anchoAbierto = "anchoAbierto"                // puntos, del panel con pestañas
    static let altoAbierto = "altoAbierto"
    static let posicionHorizontal = "posicionHorizontal"    // -1 izquierda … 0 centro … 1 derecha
    static let seguirCursor = "seguirCursor"
    static let mostrarAgentes = "mostrarAgentes"
    static let avisosAgentes = "avisosAgentes"
    static let sonidoAgentes = "sonidoAgentes"
    static let expandirAlPasar = "expandirAlPasar"
    static let retardoExpansion = "retardoExpansion"        // milisegundos
    static let velocidadAnimacion = "velocidadAnimacion"    // "rapida" | "normal" | "lenta"
    static let haptica = "haptica"
    static let mostrarMultimedia = "mostrarMultimedia"
    static let avisoCancion = "avisoCancion"
    static let usarMediaRemote = "usarMediaRemote"
    static let mostrarCalendario = "mostrarCalendario"
    static let minutosAvisoEvento = "minutosAvisoEvento"
    static let mostrarRecordatorios = "mostrarRecordatorios"
    static let avisosBateria = "avisosBateria"
    static let avisosMac = "avisosMac"                      // las notificaciones de otras apps
    static let historialPortapapeles = "historialPortapapeles"
    static let conservarPortapapeles = "conservarPortapapeles"

    static let mostrarTemporizador = "mostrarTemporizador"
    static let mostrarBandeja = "mostrarBandeja"
    static let mostrarNotas = "mostrarNotas"
    static let ordenPestanas = "ordenPestanas"              // nombres de Pestana, en orden
    static let materialNotch = "materialNotch"              // "negro" | "cristal"

    /// Valores por defecto: se registran al arrancar.
    static let valoresPorDefecto: [String: Any] = [
        estiloIsla: "flotante",
        ocultarEnReposo: false,
        separacionBorde: 4.0,
        anchoNotch: 1.0,
        altoNotch: 1.0,
        anchoAbierto: 620.0,
        altoAbierto: 262.0,
        posicionHorizontal: 0.0,
        seguirCursor: true,
        mostrarAgentes: true,
        avisosAgentes: true,
        sonidoAgentes: true,
        expandirAlPasar: true,
        retardoExpansion: 150,
        velocidadAnimacion: "normal",
        haptica: true,
        mostrarMultimedia: true,
        avisoCancion: true,
        usarMediaRemote: true,
        mostrarCalendario: true,
        minutosAvisoEvento: 10,
        mostrarRecordatorios: true,
        avisosBateria: true,
        avisosMac: true,
        historialPortapapeles: false,
        conservarPortapapeles: false,
        mostrarTemporizador: true,
        mostrarBandeja: true,
        mostrarNotas: true,
        ordenPestanas: [String](),
        materialNotch: "negro"
    ]

    static let anchosNotch = 0.5...2.5, altosNotch = 0.7...1.8
    static let anchosAbierto = 540.0...900.0, altosAbierto = 240.0...480.0

    /// Cuánto más ancha y más alta que la de fábrica se quiere la isla plegada.
    static var escalaNotch: CGSize { CGSize(width: decimal(anchoNotch, en: anchosNotch), height: decimal(altoNotch, en: altosNotch)) }
    /// Lo que mide la isla abierta.
    static var tamanoAbierto: CGSize { CGSize(width: decimal(anchoAbierto, en: anchosAbierto), height: decimal(altoAbierto, en: altosAbierto)) }

    private static func decimal(_ clave: String, en rango: ClosedRange<Double>) -> Double { min(max(decimal(clave), rango.lowerBound), rango.upperBound) }

    static func bool(_ clave: String) -> Bool { UserDefaults.standard.bool(forKey: clave) }
    static func entero(_ clave: String) -> Int { UserDefaults.standard.integer(forKey: clave) }
    static func decimal(_ clave: String) -> Double { UserDefaults.standard.double(forKey: clave) }
    static func texto(_ clave: String) -> String { UserDefaults.standard.string(forKey: clave) ?? "" }
}
