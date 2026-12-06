#!/bin/sh
# Compile le lecteur de `agy usage --json` avec les vrais fichiers de l'app et lance ses tests.
# Usage : scripts/test-antigravity-cli-parser.sh
set -eu
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/agy-parser.XXXXXX")"
trap 'rm -rf "$work"' EXIT
# Le code de premier niveau doit vivre dans un fichier nommé main.swift.
cp scripts/test-antigravity-cli-parser.swift "$work/main.swift"
swiftc \
    UsagePaceCC/Models/AntigravityUsageData.swift \
    UsagePaceCC/Services/AntigravityCLIParser.swift \
    "$work/main.swift" \
    -o "$work/test"
"$work/test" scripts/fixtures
