#!/bin/bash
# Compile Toolbar en Release signé et crée build/Toolbar.zip, à copier sur un autre Mac. Ne touche pas à /Applications.
set -euo pipefail

cd "$(dirname "$0")/.."
built="$PWD/build/Build/Products/Release/Toolbar.app"
archive="$PWD/build/Toolbar.zip"

if command -v xcodegen >/dev/null; then xcodegen generate --quiet; fi
xcodebuild -project Toolbar.xcodeproj -scheme Toolbar -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath build -quiet build
codesign --verify --strict "$built"

rm -f "$archive"
# ditto garde la signature, les attributs étendus et les liens du paquet.
ditto -c -k --sequesterRsrc --keepParent "$built" "$archive"
echo "Archive prête : $archive"
codesign -dv "$built" 2>&1 | grep -E '^(Authority|TeamIdentifier)=' 
