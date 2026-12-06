//
//  AntigravityCLIParser.swift
//  UsagePaceCC
//
//  Lecture de la sortie de `agy usage --json` (CLI officielle Antigravity).
//  Fonction pure, sans I/O : testée par `scripts/test-antigravity-cli-parser.sh`.
//

import Foundation

/// Erreurs de la source CLI (`agy`). Les messages sont affichés tels quels dans l'app.
nonisolated enum AntigravityCLIError: LocalizedError, Equatable {
    /// `agy` introuvable aux emplacements connus.
    case notInstalled
    /// `agy` n'a rien renvoyé : en pratique, il n'est pas connecté.
    case notLoggedIn
    /// `agy` n'a pas répondu dans le délai.
    case timedOut
    /// `agy` s'est arrêté avec un code d'erreur.
    case failed(status: Int32)
    /// La sortie n'a pas le format attendu (mise à jour d'`agy` ?).
    case unexpectedFormat(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "agy introuvable : installez la CLI Antigravity."
        case .notLoggedIn:
            return "agy n'est pas connecté : lancez « agy » une fois pour vous connecter."
        case .timedOut:
            return "agy n'a pas répondu à temps."
        case .failed(let status):
            return "agy s'est arrêté avec le code \(status)."
        case .unexpectedFormat(let detail):
            return "Format de « agy usage » inattendu (\(detail))."
        }
    }
}

nonisolated enum AntigravityCLIParser {

    // MARK: - Format brut de `agy usage --json`

    private struct Output: Decodable {
        let status: String?
        let command: Command?
    }

    private struct Command: Decodable {
        let name: String?
        let data: Payload?
    }

    private struct Payload: Decodable {
        let description: String?
        let groups: [Group]
    }

    private struct Group: Decodable {
        let name: String
        let description: String?
        let buckets: [Bucket]
    }

    /// Champs facultatifs : `agy` omet les valeurs vides (ex. `description` sur un seau
    /// inentamé) ; un `remaining_fraction` absent veut dire 0, c'est-à-dire quota épuisé.
    private struct Bucket: Decodable {
        let id: String?
        let name: String?
        let description: String?
        let window: String
        let remainingFraction: Double?
        let resetTime: String?

        enum CodingKeys: String, CodingKey {
            case id, name, description, window
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }

    /// `agy` renvoie `1970-01-01T00:00:00Z` pour une fenêtre pas encore entamée :
    /// toute date antérieure à 2000 est traitée comme « pas de remise à zéro prévue ».
    private static let unusedResetCutoff = Date(timeIntervalSince1970: 946_684_800)

    /// Ordre d'affichage dans un groupe : 5 h d'abord, puis la semaine, puis le reste.
    /// Les anneaux de la barre de menus lisent les deux premiers seaux (primaire = 5 h,
    /// secondaire = 7 j), comme pour Claude ; le premier groupe renvoyé par `agy` (Gemini)
    /// est donc celui des anneaux.
    private static func windowRank(_ window: String) -> Int {
        switch window.lowercased() {
        case "5h", "five_hour": return 0
        case "weekly":          return 1
        default:                return 2
        }
    }

    /// Transforme la sortie standard d'`agy usage --json` en données de l'app.
    static func parse(_ data: Data) throws -> AntigravityUsageData {
        let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AntigravityCLIError.notLoggedIn }

        let output: Output
        do {
            output = try JSONDecoder().decode(Output.self, from: Data(trimmed.utf8))
        } catch {
            throw AntigravityCLIError.unexpectedFormat("JSON illisible")
        }

        if let status = output.status, status.uppercased() != "SUCCESS" {
            throw AntigravityCLIError.unexpectedFormat("statut \(status)")
        }
        guard let payload = output.command?.data else {
            throw AntigravityCLIError.unexpectedFormat("champ command.data absent")
        }

        let buckets = payload.groups.flatMap { group in
            group.buckets
                .enumerated()
                .sorted { lhs, rhs in
                    let l = windowRank(lhs.element.window), r = windowRank(rhs.element.window)
                    return l != r ? l < r : lhs.offset < rhs.offset
                }
                .map { _, bucket in
                    AntigravityUsageData.Bucket(
                        bucketId: bucket.id ?? "\(group.name)-\(bucket.window)",
                        groupDisplayName: group.name,
                        bucketDisplayName: bucket.name ?? bucket.window,
                        resetsAt: resetDate(bucket.resetTime),
                        windowSeconds: AntigravityWindow.seconds(for: bucket.window),
                        remainingFraction: min(1, max(0, bucket.remainingFraction ?? 0))
                    )
                }
        }

        guard !buckets.isEmpty else {
            throw AntigravityCLIError.unexpectedFormat("aucune limite renvoyée")
        }
        return AntigravityUsageData(buckets: buckets, description: payload.description)
    }

    private static func resetDate(_ raw: String?) -> Date? {
        guard let raw, let date = AntigravityDateParsing.parseRFC3339(raw) else { return nil }
        return date < unusedResetCutoff ? nil : date
    }
}
