import AppKit
import IOKit.pwr_mgt
import Observation
import SwiftUI
import Vision

enum QuickAction: String, CaseIterable, Identifiable {
    case awake, mute, darkMode, color, capture, text, hideAll, missionControl, screenSaver, displayOff

    var id: Self { self }

    var title: String {
        switch self {
        case .awake: "No dormir"
        case .mute: "Silenciar"
        case .darkMode: "Claro u oscuro"
        case .color: "Copiar color"
        case .capture: "Capturar"
        case .text: "Copiar texto"
        case .hideAll: "Ocultar todo"
        case .missionControl: "Mission Control"
        case .screenSaver: "Salvapantallas"
        case .displayOff: "Apagar pantalla"
        }
    }

    var help: String {
        switch self {
        case .awake: "El Mac no se duerme mientras esté encendido"
        case .mute: "Quita o devuelve el sonido"
        case .darkMode: "Cambia el aspecto de macOS"
        case .color: "Elige un punto de la pantalla y copia su color"
        case .capture: "Copia una zona de la pantalla como imagen"
        case .text: "Copia el texto que haya en una zona de la pantalla"
        case .hideAll: "Oculta todas las apps y deja ver el escritorio"
        case .missionControl: "Enseña todas las ventanas"
        case .screenSaver: "Lo pone en marcha"
        case .displayOff: "Apaga la pantalla sin dormir el Mac"
        }
    }

    var symbol: String {
        switch self {
        case .awake: "cup.and.saucer.fill"
        case .mute: "speaker.slash.fill"
        case .darkMode: "circle.lefthalf.filled"
        case .color: "eyedropper"
        case .capture: "camera.viewfinder"
        case .text: "text.viewfinder"
        case .hideAll: "eye.slash"
        case .missionControl: "rectangle.3.group"
        case .screenSaver: "sparkles.tv"
        case .displayOff: "display"
        }
    }
}

/// Lo que se hace con un clic sin abrir nada.
@Observable
final class QuickActions {
    /// El Mac se mantiene despierto.
    private(set) var isAwake = false
    /// Lo último que ha pasado, para confirmarlo en el panel.
    private(set) var notice: String?
    @ObservationIgnored private var assertion = IOPMAssertionID(0)
    @ObservationIgnored private let audio: AudioOutput

    init(audio: AudioOutput) { self.audio = audio }

    func clearNotice() { notice = nil }

    /// - Parameter close: quita el panel de en medio en las que miran la pantalla.
    func run(_ action: QuickAction, close: () -> Void) {
        notice = nil
        switch action {
        case .awake: setAwake(!isAwake)
        case .mute: audio.toggleMuted()
        case .darkMode:
            Task {
                let result = await Shell.script("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
                if result.status != 0 { notice = "Permite a Isles usar System Events en Privacidad y seguridad › Automatización" }
            }
        case .color:
            close()
            NSColorSampler().show { @Sendable color in
                MainActor.assumeIsolated { if let hex = color.flatMap({ Color(nsColor: $0).hex }) { Self.copy("#" + hex) } }
            }
        case .capture:
            close()
            Task { _ = await Shell.run("/usr/sbin/screencapture", ["-i", "-c"]) }
        case .text:
            close()
            Task { await copyText() }
        case .hideAll:
            close()
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { app.hide() }
        case .missionControl:
            close()
            Self.open("/System/Applications/Mission Control.app")
        case .screenSaver:
            close()
            Self.open("/System/Library/CoreServices/ScreenSaverEngine.app")
        case .displayOff:
            close()
            Task { _ = await Shell.run("/usr/bin/pmset", ["displaysleepnow"]) }
        }
    }

    /// macOS lo suelta solo si Isles se cierra.
    private func setAwake(_ on: Bool) {
        if on {
            isAwake = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Isles: no dormir" as CFString, &assertion) == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(assertion)
            isAwake = false
        }
    }

    private func copyText() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "isles-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = await Shell.run("/usr/sbin/screencapture", ["-i", file.path])
        // Sin archivo es que se ha cancelado.
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        guard let text = await Self.text(in: file), !text.isEmpty else { return NSSound.beep() }
        Self.copy(text)
    }

    nonisolated static func text(in image: URL) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { @Sendable in
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.automaticallyDetectsLanguage = true
                try? VNImageRequestHandler(url: image).perform([request])
                done.resume(returning: request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"))
            }
        }
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func open(_ path: String) { NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: .init()) }
}
