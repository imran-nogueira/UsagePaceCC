//
// Test du lecteur de `agy usage --json`, compilé avec les vrais fichiers de l'app
// (pas de copie du code) par scripts/test-antigravity-cli-parser.sh.
//

import Foundation

var failures = 0
func check(_ condition: Bool, _ message: String) {
    if condition { print("ok   \(message)") } else { print("FAIL \(message)"); failures += 1 }
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.0001 }

let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
let real = try Data(contentsOf: fixtures.appendingPathComponent("agy-usage-real.json"))

// 1. Vraie sortie d'agy : Gemini 5 h puis Gemini semaine en tête (anneaux), Claude/GPT ensuite.
let usage = try AntigravityCLIParser.parse(real)
check(usage.buckets.map(\.bucketId) == ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"], "ordre des seaux : 5 h avant la semaine, Gemini d'abord")
check(usage.primary?.bucketId == "gemini-5h", "anneau primaire = Gemini 5 h")
check(usage.secondary?.bucketId == "gemini-weekly", "anneau secondaire = Gemini semaine")
check(near(usage.primary!.usagePercentage, (1 - 0.9515637755393982) * 100), "Gemini 5 h utilisé = 1 - remaining_fraction")
check(near(usage.secondary!.usagePercentage, (1 - 0.9878909587860107) * 100), "Gemini semaine utilisé = 1 - remaining_fraction")
check(usage.primary?.windowSeconds == 18_000 && usage.secondary?.windowSeconds == 604_800, "durées de fenêtre 5 h / 7 j")
let iso = ISO8601DateFormatter()
check(usage.primary?.resetsAt == iso.date(from: "2026-12-06T23:35:51Z"), "remise à zéro Gemini 5 h lue")
check(usage.secondary?.resetsAt == iso.date(from: "2026-12-13T18:35:51Z"), "remise à zéro Gemini semaine lue")

// 2. Cas 1970 : groupe pas encore utilisé → pas de date de remise à zéro, 0 % utilisé.
let unused = usage.buckets.filter { $0.groupDisplayName == "Claude and GPT models" }
check(unused.count == 2, "groupe Claude/GPT présent")
check(unused.allSatisfy { $0.resetsAt == nil }, "reset_time 1970 → pas de date")
check(unused.allSatisfy { $0.usagePercentage == 0 }, "groupe inutilisé → 0 %")

// 3. Sorties anormales : erreurs claires, jamais de plantage.
func expectError(_ text: String, _ expected: AntigravityCLIError, _ label: String) {
    do {
        _ = try AntigravityCLIParser.parse(Data(text.utf8))
        check(false, label)
    } catch let error as AntigravityCLIError {
        check(error == expected, "\(label) → \(error.errorDescription ?? "")")
    } catch {
        check(false, "\(label) : erreur inattendue \(error)")
    }
}
expectError("", .notLoggedIn, "sortie vide (agy non connecté)")
expectError("  \n", .notLoggedIn, "sortie blanche")
expectError("pas du json", .unexpectedFormat("JSON illisible"), "texte non JSON")
expectError(#"{"status":"ERROR"}"#, .unexpectedFormat("statut ERROR"), "statut d'échec")
expectError(#"{"status":"SUCCESS","command":{"name":"usage"}}"#, .unexpectedFormat("champ command.data absent"), "data absent")
expectError(#"{"status":"SUCCESS","command":{"data":{"groups":[]}}}"#, .unexpectedFormat("aucune limite renvoyée"), "aucun groupe")

// 4. Fenêtre inconnue et fraction hors bornes : gardées, bornées, sans planter.
let odd = #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"G","buckets":[{"id":"x","name":"X","window":"monthly","remaining_fraction":1.4,"reset_time":"2027-01-01T00:00:00Z"}]}]}}}"#
let oddUsage = try AntigravityCLIParser.parse(Data(odd.utf8))
check(oddUsage.primary?.windowSeconds == nil, "fenêtre inconnue → durée nil")
check(oddUsage.primary?.usagePercentage == 0, "fraction > 1 bornée à 0 % utilisé")

// 5. Quota épuisé sérialisé sans `remaining_fraction` (omitempty) → 100 % utilisé, pas d'erreur.
let empty = #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","reset_time":"2027-01-01T00:00:00Z"}]}]}}}"#
let emptyUsage = try AntigravityCLIParser.parse(Data(empty.utf8))
check(emptyUsage.primary?.usagePercentage == 100, "remaining_fraction absent → 100 % utilisé")
check(emptyUsage.primary?.bucketId == "Gemini Models-5h", "id absent → identifiant de repli")

print(failures == 0 ? "\nTous les tests passent." : "\n\(failures) échec(s).")
exit(failures == 0 ? 0 : 1)
