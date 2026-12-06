//
//  AntigravityCLIRunner.swift
//  UsagePaceCC
//
//  Lance `agy usage --json` (CLI officielle Antigravity) et renvoie le quota lu.
//  Remplace la source « trousseau » d'origine : aucune lecture du trousseau
//  d'Antigravity, aucun client OAuth. La session est celle d'`agy`, déjà connecté.
//

import Foundation

nonisolated enum AntigravityCLIRunner {

    /// Délai maximal d'une exécution d'`agy usage`.
    static let timeout: TimeInterval = 20

    /// Une app lancée depuis le Finder n'hérite pas du PATH du shell : on cherche `agy`
    /// aux emplacements d'installation connus, puis dans le PATH du processus.
    static func locateExecutable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            candidates += path.split(separator: ":").map { "\($0)/agy" }
        }
        return candidates
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Exécute `agy usage --json` hors du thread principal et livre le résultat sur le thread principal.
    static func fetchUsage(completion: @escaping (Result<AntigravityUsageData, Error>) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try runSync() }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Exécution synchrone (à appeler hors du thread principal).
    static func runSync() throws -> AntigravityUsageData {
        guard let executable = locateExecutable() else { throw AntigravityCLIError.notInstalled }

        let process = Process()
        process.executableURL = executable
        process.arguments = ["usage", "--json"]
        var environment = ProcessInfo.processInfo.environment
        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        process.environment = environment

        let stdout = Pipe()
        process.standardOutput = stdout
        // Les journaux d'agy partent sur stderr : ignorés, pour ne pas remplir un tube jamais lu.
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        // Lecture de stdout en parallèle : une sortie plus grosse que le tampon du tube
        // bloquerait sinon `agy` et déclencherait un faux délai dépassé.
        var output = Data()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            output = stdout.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            throw AntigravityCLIError.notInstalled
        }

        if exited.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = exited.wait(timeout: .now() + 2)
            throw AntigravityCLIError.timedOut
        }
        readDone.wait()

        guard process.terminationStatus == 0 else {
            throw AntigravityCLIError.failed(status: process.terminationStatus)
        }
        return try AntigravityCLIParser.parse(output)
    }
}
