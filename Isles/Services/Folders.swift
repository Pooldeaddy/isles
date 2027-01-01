import AppKit
import Observation
import QuickLookThumbnailing

/// Algo que hay dentro de una carpeta.
nonisolated struct FolderFile: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let kind: String
    let added: Date, modified: Date, created: Date
    /// Una carpeta en la que se puede entrar; una app también es un directorio, pero no cuenta.
    let isFolder: Bool

    var id: URL { url }
}

/// Lo que hay en una carpeta, al día: macOS avisa cuando algo entra o sale.
@Observable
final class FolderContents: Identifiable {
    enum State { case loading, ready, denied, missing }

    let url: URL
    private(set) var state = State.loading
    private(set) var files: [FolderFile] = [] { didSet { sorted = nil } }

    @ObservationIgnored private var sorted: (order: FolderOptions.Order, files: [FolderFile])?
    @ObservationIgnored private var watcher: (any DispatchSourceFileSystemObject)?
    @ObservationIgnored private var loading: Task<Void, Never>?

    init(url: URL) {
        self.url = url
        reload()
    }

    isolated deinit {
        loading?.cancel()
        watcher?.cancel()
    }

    func files(by order: FolderOptions.Order) -> [FolderFile] {
        let files = files
        if let sorted, sorted.order == order { return sorted.files }
        let byName: (FolderFile, FolderFile) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let new: [FolderFile] = switch order {
        case .name: files.sorted(by: byName)
        case .added: files.sorted { $0.added > $1.added }
        case .modified: files.sorted { $0.modified > $1.modified }
        case .created: files.sorted { $0.created > $1.created }
        case .kind: files.sorted { $0.kind == $1.kind ? byName($0, $1) : $0.kind.localizedStandardCompare($1.kind) == .orderedAscending }
        }
        sorted = (order, new)
        return new
    }

    func reload(after delay: Duration = .zero) {
        loading?.cancel()
        loading = Task { [weak self, url] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let result = await Self.read(url)
            guard !Task.isCancelled, let self else {
                if case .files(_, let descriptor) = result, descriptor >= 0 { close(descriptor) }
                return
            }
            switch result {
            case .files(let new, let descriptor):
                if new != files { files = new }
                state = .ready
                watch(descriptor)
            case .denied: (files, state) = ([], .denied)
            case .missing: (files, state) = ([], .missing)
            }
        }
    }

    private func watch(_ descriptor: Int32) {
        watcher?.cancel()
        watcher = nil
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { @Sendable [weak self] in
            // Una descarga cambia la carpeta muchas veces seguidas.
            MainActor.assumeIsolated { self?.reload(after: .milliseconds(300)) }
        }
        source.setCancelHandler { @Sendable in close(descriptor) }
        source.resume()
        watcher = source
    }

    private nonisolated enum Reading: Sendable { case files([FolderFile], descriptor: Int32), denied, missing }

    /// Fuera del hilo principal: la primera vez macOS puede preguntar, y espera a la respuesta.
    @concurrent private static func read(_ url: URL) async -> Reading {
        let keys: Set<URLResourceKey> = [.localizedNameKey, .localizedTypeDescriptionKey, .addedToDirectoryDateKey, .contentModificationDateKey, .creationDateKey, .isDirectoryKey, .isPackageKey]
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            let files = urls.map { url in
                let values = try? url.resourceValues(forKeys: keys)
                return FolderFile(url: url, name: values?.localizedName ?? url.lastPathComponent, kind: values?.localizedTypeDescription ?? "",
                                  added: values?.addedToDirectoryDate ?? .distantPast, modified: values?.contentModificationDate ?? .distantPast,
                                  created: values?.creationDate ?? .distantPast, isFolder: values?.isDirectory == true && values?.isPackage != true)
            }
            return .files(files, descriptor: open(url.path, O_EVTONLY))
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .denied
        }
    }
}

/// Las carpetas de la barra. Cada una se lee una vez, aunque salga en varias pantallas.
final class Folders {
    private var known: [String: FolderContents] = [:]

    func contents(of path: String) -> FolderContents {
        if let found = known[path] { return found }
        let new = FolderContents(url: URL(filePath: path, directoryHint: .isDirectory))
        known[path] = new
        return new
    }

    /// Mueve lo que se suelta sobre una carpeta o, si viene de otro disco, lo copia, como el Finder. Nunca pisa nada: si el nombre está cogido, añade un número.
    @concurrent static func move(_ files: [URL], to folder: URL) async -> Bool {
        let manager = FileManager.default
        var isDone = true
        for file in files where file.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL {
            var target = folder.appending(path: file.lastPathComponent)
            var number = 2
            while manager.fileExists(atPath: target.path) {
                let name = file.deletingPathExtension().lastPathComponent + " \(number)"
                target = folder.appending(path: file.pathExtension.isEmpty ? name : name + "." + file.pathExtension)
                number += 1
            }
            do {
                if volume(of: file) == volume(of: folder) { try manager.moveItem(at: file, to: target) } else { try manager.copyItem(at: file, to: target) }
            } catch { isDone = false }
        }
        return isDone
    }

    private nonisolated static func volume(of url: URL) -> URL? {
        (try? url.resourceValues(forKeys: [.volumeURLKey]))?.volume
    }
}

/// Miniaturas de Vista Rápida.
enum Thumbnails {
    private static let known: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 300
        return cache
    }()

    private static func key(_ file: FolderFile) -> NSString { "\(file.modified.timeIntervalSince1970) \(file.url.path)" as NSString }

    static func cached(_ file: FolderFile) -> NSImage? { known.object(forKey: key(file)) }

    static func image(for file: FolderFile) async -> NSImage? {
        if let found = cached(file) { return found }
        guard !file.isFolder, let made = await make(file.url) else { return nil }
        let image = NSImage(cgImage: made, size: .zero)
        known.setObject(image, forKey: key(file))
        return image
    }

    @concurrent private static func make(_ url: URL) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 72, height: 72), scale: 2, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}
