#!/bin/bash
# Compile Toolbar en Release, remplace /Applications/Toolbar.app et relance l'app. Sans sudo.
set -euo pipefail

cd "$(dirname "$0")/.."
bundle_id="com.nicolasdeloyer.toolbar"
built="$PWD/build/Build/Products/Release/Toolbar.app"
target="/Applications/Toolbar.app"

# Une autre app du même nom n'est jamais remplacée.
if [[ -e "$target" ]]; then
    installed_id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$target/Contents/Info.plist" 2>/dev/null || true)
    if [[ "$installed_id" != "$bundle_id" ]]; then
        echo "Arrêt : $target est une autre app (${installed_id:-identifiant inconnu})." >&2
        exit 1
    fi
fi

if command -v xcodegen >/dev/null; then xcodegen generate --quiet; fi
xcodebuild -project Toolbar.xcodeproj -scheme Toolbar -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath build -quiet build
codesign --verify --strict "$built"

# Copie complète et vérifiée avant de toucher à la version installée.
staging=$(mktemp -d /Applications/.toolbar-install.XXXXXX)
trap 'rm -rf "$staging"' EXIT
ditto "$built" "$staging/Toolbar.app"
codesign --verify --strict "$staging/Toolbar.app"

# Seulement les copies de build/ et de /Applications.
quit() { pkill -f "^($built|$target)/Contents/MacOS/Toolbar" || true; }
quit
for _ in {1..20}; do
    pgrep -f "^($built|$target)/Contents/MacOS/Toolbar" >/dev/null || break
    sleep 0.25
done

if [[ -e "$target" ]]; then mv "$target" "$staging/precedente.app"; fi
mv "$staging/Toolbar.app" "$target"
# macOS refuse parfois l'ouverture juste après l'arrêt de l'ancienne version (erreur -600).
for attempt in {1..10}; do
    if open "$target" 2>/dev/null; then break; fi
    if [[ $attempt == 10 ]]; then
        echo "Installée, mais macOS refuse de la lancer : ouvrez $target." >&2
        exit 1
    fi
    sleep 1
done
echo "Toolbar est installée et lancée depuis $target."
