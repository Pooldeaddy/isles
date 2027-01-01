// swift-tools-version: 6.0
// Isla para macOS — paquete Swift. Ábrelo con Xcode o compila con `scripts/compilar.sh`.
import PackageDescription

let paquete = Package(
    name: "Isla",
    defaultLocalization: "es",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Isla",
            path: "Sources/Isla",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("EventKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                // Incrusta el Info.plist en el binario para que `swift run` también pida permisos.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist", "-Xlinker", "Recursos/Info.plist"])
            ]
        )
    ]
)
