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
    /// Délai laissé à `agy` (puis à la lecture de sa sortie) après un signal d'arrêt.
    private static let grace: TimeInterval = 2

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

    // MARK: - Une seule exécution à la fois

    private static let lock = NSLock()
    /// Appelants en attente de l'exécution en cours ; `nil` quand aucune exécution ne tourne.
    nonisolated(unsafe) private static var waiters: [(Result<AntigravityUsageData, Error>) -> Void]?

    /// Exécute `agy usage --json` hors du thread principal et livre le résultat sur le thread
    /// principal. Les appels qui arrivent pendant une exécution partagent son résultat au lieu
    /// de lancer un second `agy`.
    static func fetchUsage(completion: @escaping (Result<AntigravityUsageData, Error>) -> Void) {
        lock.lock()
        if waiters != nil {
            waiters?.append(completion)
            lock.unlock()
            return
        }
        waiters = [completion]
        lock.unlock()

        DispatchQueue.global(qos: .utility).async {
            let result = Result { try runSync() }
            lock.lock()
            let callbacks = waiters ?? []
            waiters = nil
            lock.unlock()
            DispatchQueue.main.async { callbacks.forEach { $0(result) } }
        }
    }

    // MARK: - Exécution

    /// Tampon de sortie partagé entre le thread de lecture et l'appelant.
    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    /// Exécution synchrone (à appeler hors du thread principal). Ne bloque jamais plus de
    /// `timeout` + 2 × `grace` secondes.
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
        let output = OutputBox()
        let readDone = DispatchSemaphore(value: 0)
        let reader = stdout.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            output.set(reader.readDataToEndOfFile())
            readDone.signal()
        }

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            try? stdout.fileHandleForWriting.close()
            throw AntigravityCLIError.notInstalled
        }
        // Le parent n'écrit jamais dans le tube : on ferme son extrémité d'écriture pour que la
        // lecture reçoive la fin de fichier dès que `agy` (et ses éventuels enfants) la ferment.
        try? stdout.fileHandleForWriting.close()

        if exited.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + grace) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
            }
            try? reader.close()
            throw AntigravityCLIError.timedOut
        }

        // Un enfant d'`agy` qui aurait hérité de stdout garderait le tube ouvert : on n'attend
        // la fin de la lecture que brièvement, puis on ferme pour libérer le thread de lecture.
        if readDone.wait(timeout: .now() + grace) == .timedOut {
            try? reader.close()
            throw AntigravityCLIError.timedOut
        }

        guard process.terminationStatus == 0 else {
            throw AntigravityCLIError.failed(status: process.terminationStatus)
        }
        return try AntigravityCLIParser.parse(output.get())
    }
}
