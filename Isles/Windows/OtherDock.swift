import AppKit

/// Docks de terceros, como Dock+: ocupan el borde inferior y macOS no los descuenta de `visibleFrame`.
enum OtherDock {
    /// Lo que se levanta la barra para quedar por encima. Su ventana es transparente y más alta que lo
    /// que se ve, así que la altura real no se puede leer.
    static let clearance: CGFloat = 78

    static func isPresent(on display: CGDirectDisplayID) -> Bool {
        let screen = CGDisplayBounds(display)
        let level = Int(CGWindowLevelForKey(.dockWindow))
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.contains { window in
            guard window[kCGWindowLayer] as? Int == level,
                  let pid = window[kCGWindowOwnerPID] as? pid_t, pid != getpid(),
                  let dictionary = window[kCGWindowBounds] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary),
                  screen.contains(CGPoint(x: bounds.midX, y: bounds.midY)),
                  bounds.maxY >= screen.maxY - 1, bounds.width >= screen.width / 4, bounds.height < screen.height
            else { return false }
            return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier != "com.apple.dock"
        }
    }
}
