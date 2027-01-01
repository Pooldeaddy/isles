import Foundation

/// Ejecuta un programa del sistema sin parar la app.
nonisolated enum Shell {
    struct Result: Sendable {
        let status: Int32
        let output: String
        let error: String
    }

    static func run(_ path: String, _ arguments: [String]) async -> Result {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { @Sendable in
                let process = Process(), output = Pipe(), error = Pipe()
                process.executableURL = URL(filePath: path)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = output
                process.standardError = error
                do { try process.run() } catch {
                    return done.resume(returning: Result(status: -1, output: "", error: error.localizedDescription))
                }
                // Leer antes de esperar: si se llena la tubería, el programa no acabaría nunca.
                let text = output.fileHandleForReading.readDataToEndOfFile()
                let problem = error.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                done.resume(returning: Result(status: process.terminationStatus, output: String(decoding: text, as: UTF8.self), error: String(decoding: problem, as: UTF8.self)))
            }
        }
    }

    static func script(_ source: String) async -> Result { await run("/usr/bin/osascript", ["-e", source]) }
}
