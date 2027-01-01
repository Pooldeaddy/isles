// Escribe el diseño de la ventana del DMG (.DS_Store) directamente en el disco montado:
// tamaño, fondo y posición de los iconos. Así no depende de Finder ni de las preferencias del Mac donde se compila.
// Uso: swift disenar-dmg.swift "/Volumes/Instalar Isles"
import Foundation

let montaje = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let fondo = montaje.appendingPathComponent(".fondo/fondo.tiff")

extension Data {
    mutating func u32(_ v: Int) { Swift.withUnsafeBytes(of: UInt32(v).bigEndian) { append(contentsOf: $0) } }
    mutating func texto(_ s: String) { append(contentsOf: s.utf8) }
}

// ── Registros: (archivo, código, tipo y datos) ──

func blob(_ d: Data) -> Data { var r = Data(); r.texto("blob"); r.u32(d.count); r.append(d); return r }
func plist(_ d: [String: Any]) -> Data { blob(try! PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0)) }
func posicion(_ x: Int, _ y: Int) -> Data {
    var d = Data(); d.u32(x); d.u32(y); d.u32(0xFFFF_FFFF); d.u32(0xFFFF_0000)
    return blob(d)
}
func fijo(_ tipo: String, _ valor: Data) -> Data { var r = Data(); r.texto(tipo); r.append(valor); return r }

/// Registro «Alias» clásico (versión 2) que apunta al fondo; macOS ya no ofrece una función para crearlo.
func crearAlias() throws -> Data {
    let fm = FileManager.default
    func atributos(_ url: URL) throws -> (id: Int, creado: Int) {
        let a = try fm.attributesOfItem(atPath: url.path)
        let creado = (a[.creationDate] as? Date ?? Date()).timeIntervalSince1970 + 2_082_844_800   // segundos desde 1904
        return ((a[.systemFileNumber] as? Int) ?? 0, Int(creado))
    }
    let volumen = montaje.lastPathComponent, archivo = fondo.lastPathComponent
    let carpeta = fondo.deletingLastPathComponent()
    let v = try atributos(montaje), c = try atributos(carpeta), a = try atributos(fondo)

    func pascal(_ s: String, _ ancho: Int) -> Data {
        let b = Data(s.utf8.prefix(ancho - 1))
        return Data([UInt8(b.count)]) + b + Data(count: ancho - 1 - b.count)
    }
    func u16(_ v: Int) -> Data { Data([UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]) }
    func u32(_ v: Int) -> Data { var d = Data(); d.u32(v); return d }
    func etiqueta(_ n: Int, _ d: Data) -> Data { u16(n) + u16(d.count) + d + Data(count: d.count % 2) }
    func unicode(_ s: String) -> Data { u16(s.utf16.count) + s.data(using: .utf16BigEndian)! }

    var r = Data()
    r += u16(0) + pascal(volumen, 28) + u32(v.creado) + Data("H+".utf8) + u16(0)
    r += u32(c.id) + pascal(archivo, 64) + u32(a.id) + u32(a.creado) + Data(count: 8)
    r += u16(0xFFFF) + u16(0xFFFF) + u32(0) + Data(count: 2) + Data(count: 10)
    r += etiqueta(0, Data(carpeta.lastPathComponent.utf8))
    r += etiqueta(1, u32(c.id))
    r += etiqueta(2, Data("\(volumen):\(carpeta.lastPathComponent):\(archivo)".utf8))
    r += etiqueta(14, unicode(archivo))
    r += etiqueta(15, unicode(volumen))
    r += etiqueta(18, Data("/\(carpeta.lastPathComponent)/\(archivo)".utf8))
    r += etiqueta(19, Data(montaje.path.utf8))
    r += u16(0xFFFF) + u16(0)
    return Data(count: 4) + u16(r.count + 8) + u16(2) + r
}

// La imagen de fondo se referencia de dos formas: alias (macOS antiguos) y marcador (recientes).
let alias = try crearAlias()
let marcador = try fondo.bookmarkData()

let ventana: [String: Any] = [
    "ContainerShowSidebar": false, "ShowSidebar": false, "ShowToolbar": false, "ShowStatusBar": false,
    "ShowPathbar": false, "ShowTabView": false, "SidebarWidth": 0, "WindowBounds": "{{300, 300}, {640, 428}}"
]
let iconos: [String: Any] = [
    "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 128.0, "textSize": 13.0, "labelOnBottom": true,
    "showIconPreview": true, "showItemInfo": false, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
    "scrollPositionX": 0.0, "scrollPositionY": 0.0, "backgroundType": 2, "backgroundImageAlias": alias,
    "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0
]
var uno = Data(); uno.u32(1)

// Orden obligatorio: por nombre y, dentro de cada nombre, por código.
let registros: [(String, String, Data)] = [
    (".", "bwsp", plist(ventana)),
    (".", "icvl", fijo("type", Data("icnv".utf8))),
    (".", "icvp", plist(iconos)),
    (".", "pBBk", blob(marcador)),
    (".", "vSrn", fijo("long", uno)),
    ("Aplicaciones", "Iloc", posicion(470, 195)),
    ("Isles.app", "Iloc", posicion(170, 195))
]

// ── Hoja única del árbol ──

var hoja = Data(); hoja.u32(0); hoja.u32(registros.count)
for (nombre, codigo, datos) in registros {
    let utf16 = nombre.data(using: .utf16BigEndian)!
    hoja.u32(utf16.count / 2); hoja.append(utf16); hoja.texto(codigo); hoja.append(datos)
}
let bitsHoja = 13                                   // bloque de 8 KB
precondition(hoja.count <= 1 << bitsHoja, "El diseño no cabe en una hoja: \(hoja.count) bytes")

// ── Contenedor: bloques de tamaño potencia de dos; dirección = desplazamiento | log2(tamaño) ──

let dirRaiz = 0x800, dirArbol = 0x20, dirHoja = 0x2000
var raiz = Data(); raiz.u32(3); raiz.u32(0)
let direcciones = [dirRaiz | 11, dirArbol | 5, dirHoja | bitsHoja]
for i in 0..<256 { raiz.u32(i < direcciones.count ? direcciones[i] : 0) }
raiz.u32(1); raiz.append(4); raiz.texto("DSDB"); raiz.u32(1)
let ocupados = [5, 11, bitsHoja]
for bits in 0..<32 {
    // Quedan libres los bloques 2^n que no usan ni la cabecera (0–0x20) ni los tres anteriores.
    let libre = bits > 5 && bits < 31 && !ocupados.contains(bits)
    raiz.u32(libre ? 1 : 0)
    if libre { raiz.u32(1 << bits) }
}

var arbol = Data(); for v in [2, 0, registros.count, 1, 0x1000] { arbol.u32(v) }

var archivo = Data(count: 4 + dirHoja + (1 << bitsHoja))
func poner(_ d: Data, en desplazamiento: Int) { archivo.replaceSubrange(desplazamiento..<desplazamiento + d.count, with: d) }
var cabecera = Data(); cabecera.u32(1); cabecera.texto("Bud1")
cabecera.u32(dirRaiz); cabecera.u32(0x800); cabecera.u32(dirRaiz)
poner(cabecera, en: 0)
poner(arbol, en: 4 + dirArbol)
poner(raiz, en: 4 + dirRaiz)
poner(hoja, en: 4 + dirHoja)
try archivo.write(to: montaje.appendingPathComponent(".DS_Store"))
