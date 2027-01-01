import AppKit

/// Los iconos que se han puesto a mano a una app. Isles guarda su propia copia.
enum CustomIcons {
    private static let folder = URL.isles.appending(path: "Iconos")
    private static let known = NSCache<NSString, NSImage>()

    static func image(named name: String?) -> NSImage? {
        guard let name else { return nil }
        if let found = known.object(forKey: name as NSString) { return found }
        guard let image = NSImage(contentsOf: folder.appending(path: name)) else { return nil }
        known.setObject(image, forKey: name as NSString)
        return image
    }

    /// - Returns: el nombre con el que queda guardado.
    static func save(_ file: URL) -> String? {
        guard let image = NSImage(contentsOf: file) else { return nil }
        // Sin pasar de lo que se llega a ver, y siempre con su proporción.
        let side: CGFloat = 512, scale = min(side / max(image.size.width, 1), side / max(image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        let name = UUID().uuidString + ".png"
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? data.write(to: folder.appending(path: name), options: .atomic)) == nil ? nil : name
    }
}
