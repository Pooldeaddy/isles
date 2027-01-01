import AppKit
import SwiftUI

final class SettingsWindow {
    private let model: BarModel
    private var window: NSWindow?

    init(model: BarModel) { self.model = model }

    func show() {
        model.open = nil
        if window == nil {
            let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            new.title = "Ajustes de Isles"
            new.isReleasedWhenClosed = false
            new.contentMinSize = NSSize(width: 760, height: 520)
            new.contentViewController = NSHostingController(rootView: SettingsView().environment(model).environment(model.config))
            new.setContentSize(NSSize(width: 860, height: 620))
            new.center()
            window = new
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
