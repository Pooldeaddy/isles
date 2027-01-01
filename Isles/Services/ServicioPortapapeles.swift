// Historial de lo último copiado: textos, imágenes y archivos. Solo en memoria, salvo que se pida conservarlo.
import AppKit
import CryptoKit
import ImageIO

struct Recorte: Codable, Identifiable, Equatable {
    var id = UUID()
    var texto = ""
    /// El nombre del PNG, que sale de su contenido: la misma imagen copiada dos veces es una sola.
    var imagen: String?
    var rutas: [String] = []

    init(texto: String) { self.texto = texto }
    init(imagen: String) { self.imagen = imagen }
    init(rutas: [String]) { self.rutas = rutas }

    func esLoMismo(que otro: Recorte) -> Bool { texto == otro.texto && imagen == otro.imagen && rutas == otro.rutas }

    var titulo: String {
        if imagen != nil { return "Imagen" }
        guard let primera = rutas.first else { return texto }
        let nombre = (primera as NSString).lastPathComponent
        return rutas.count == 1 ? nombre : "\(nombre) y \(rutas.count - 1) más"
    }
}

@MainActor
final class ServicioPortapapeles: ObservableObject {
    @Published private(set) var elementos: [Recorte] = [] {
        didSet { if conserva, activo, elementos != oldValue { guardar() } }
    }
    /// Conservar el historial en disco al cerrar. Al apagarlo se borra lo guardado.
    @Published private(set) var conserva = UserDefaults.standard.bool(forKey: Ajuste.conservarPortapapeles)

    private let archivo = URL.isles.appending(path: "portapapeles.json")
    private let carpeta = URL.isles.appending(path: "Portapapeles")
    /// Las imágenes que no están en disco.
    private var imagenes: [String: Data] = [:]
    private let miniaturas = NSCache<NSString, NSImage>()

    static let maximo = 150
    private static let pesoMaximo = 40_000_000
    private var ultimaCuenta = NSPasteboard.general.changeCount
    private var reloj: Timer?

    /// Tipos que marcan contenido sensible (gestores de contraseñas). Ver nspasteboard.org.
    private let tiposPrivados: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"),
        .init("org.nspasteboard.TransientType"),
        .init("com.agilebits.onepassword")
    ]

    /// Solo vigila el portapapeles mientras algún módulo lo necesita. Al parar olvida lo que tenía en
    /// memoria; lo conservado en disco sigue ahí para la próxima vez.
    var activo = false {
        didSet {
            guard activo != oldValue else { return }
            reloj?.invalidate()
            reloj = nil
            guard activo else { elementos.removeAll(); imagenes.removeAll(); return }
            if conserva { cargar() }
            ultimaCuenta = NSPasteboard.general.changeCount
            reloj = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.revisar() }
            }
            reloj?.tolerance = 0.3
        }
    }

    private func revisar() {
        let tablero = NSPasteboard.general
        guard tablero.changeCount != ultimaCuenta else { return }
        ultimaCuenta = tablero.changeCount
        let tipos = tablero.types ?? []
        guard tiposPrivados.isDisjoint(with: tipos) else { return }
        if tipos.contains(.fileURL), let urls = tablero.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return poner(Recorte(rutas: urls.map(\.path)))
        }
        // Word o Excel copian también una imagen del texto: si hay texto, cuenta el texto.
        if let texto = tablero.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !texto.isEmpty {
            return poner(Recorte(texto: texto))
        }
        guard let tipo = [NSPasteboard.PasteboardType.png, .tiff].first(where: tipos.contains), let datos = tablero.data(forType: tipo), datos.count < Self.pesoMaximo * 4 else { return }
        let cuenta = ultimaCuenta
        Task {
            guard let png = await Self.png(datos, yaEs: tipo == .png), png.count < Self.pesoMaximo, activo, cuenta == ultimaCuenta else { return }
            let nombre = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined() + ".png"
            imagenes[nombre] = png
            poner(Recorte(imagen: nombre))
        }
    }

    @concurrent private nonisolated static func png(_ datos: Data, yaEs: Bool) async -> Data? {
        yaEs ? datos : NSBitmapImageRep(data: datos)?.representation(using: .png, properties: [:])
    }

    private func poner(_ nuevo: Recorte) {
        var lista = elementos.filter { !$0.esLoMismo(que: nuevo) }
        lista.insert(nuevo, at: 0)
        elementos = Array(lista.prefix(Self.maximo))
        limpiarImagenes()
    }

    func copiar(_ recorte: Recorte) {
        let tablero = NSPasteboard.general
        tablero.clearContents()
        if let imagen = recorte.imagen {
            guard let datos = datos(de: imagen) else { return }
            tablero.setData(datos, forType: .png)
            // Muchas apps solo entienden TIFF.
            if let tiff = NSImage(data: datos)?.tiffRepresentation { tablero.setData(tiff, forType: .tiff) }
        } else if !recorte.rutas.isEmpty {
            tablero.writeObjects(recorte.rutas.map { URL(filePath: $0) as NSURL })
        } else {
            tablero.setString(recorte.texto, forType: .string)
        }
        ultimaCuenta = tablero.changeCount
        var lista = elementos.filter { !$0.esLoMismo(que: recorte) }
        lista.insert(recorte, at: 0)
        elementos = lista
    }

    func quitar(_ recorte: Recorte) {
        elementos.removeAll { $0.id == recorte.id }
        limpiarImagenes()
    }

    func vaciar() {
        elementos.removeAll()
        limpiarImagenes()
    }

    // MARK: Imágenes

    private func datos(de nombre: String) -> Data? { imagenes[nombre] ?? (try? Data(contentsOf: carpeta.appending(path: nombre))) }

    func miniatura(de recorte: Recorte) -> NSImage? {
        guard let nombre = recorte.imagen else { return nil }
        if let lista = miniaturas.object(forKey: nombre as NSString) { return lista }
        guard let datos = datos(de: nombre), let origen = CGImageSourceCreateWithData(datos as CFData, nil),
              let imagen = CGImageSourceCreateThumbnailAtIndex(origen, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary) else { return nil }
        let mini = NSImage(cgImage: imagen, size: NSSize(width: imagen.width / 2, height: imagen.height / 2))
        miniaturas.setObject(mini, forKey: nombre as NSString)
        return mini
    }

    /// Las que ya no salen en el historial.
    private func limpiarImagenes() {
        let usadas = Set(elementos.compactMap(\.imagen))
        imagenes = imagenes.filter { usadas.contains($0.key) }
        guard conserva, activo else { return }
        for nombre in (try? FileManager.default.contentsOfDirectory(atPath: carpeta.path)) ?? [] where nombre.hasSuffix(".png") && !usadas.contains(nombre) {
            try? FileManager.default.removeItem(at: carpeta.appending(path: nombre))
        }
    }

    // MARK: En disco

    func conservar(_ valor: Bool) {
        if !valor {
            // Lo que se ve sigue en memoria hasta cerrar.
            for nombre in elementos.compactMap(\.imagen) where imagenes[nombre] == nil { imagenes[nombre] = datos(de: nombre) }
        }
        conserva = valor
        UserDefaults.standard.set(valor, forKey: Ajuste.conservarPortapapeles)
        if valor {
            if activo { guardar() }
        } else {
            try? FileManager.default.removeItem(at: archivo)
            try? FileManager.default.removeItem(at: carpeta)
        }
    }

    private func guardar() {
        for (nombre, datos) in imagenes { savePrivately(datos, to: carpeta.appending(path: nombre)) }
        imagenes.removeAll()
        if let datos = try? JSONEncoder().encode(elementos) { savePrivately(datos, to: archivo) }
    }

    private func cargar() {
        guard let datos = try? Data(contentsOf: archivo) else { return }
        if let guardados = try? JSONDecoder().decode([Recorte].self, from: datos) {
            elementos = Array(guardados.prefix(Self.maximo))
        } else if let textos = try? JSONDecoder().decode([String].self, from: datos) {
            // De cuando solo guardaba textos.
            elementos = textos.map { Recorte(texto: $0) }
        }
    }
}
