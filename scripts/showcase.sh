#!/bin/bash
# Refait les images de la page GitHub (docs/images) avec des données fictives, à partir de Tests/ShowcaseTests.swift.
# barre-de-menus.png n'est pas refaite ici. Demande ffmpeg pour barre.gif. N'installe et ne lance pas l'app.
set -euo pipefail

cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

TEST_RUNNER_SHOWCASE_DIR="$work" xcodebuild -quiet -project Toolbar.xcodeproj -scheme Toolbar \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath build test \
    -only-testing:'ToolbarTests/showcasePanels(image:)' \
    -only-testing:'ToolbarTests/showcaseBarStates()' \
    -only-testing:'ToolbarTests/showcaseBarLoop()'

# Une seule palette pour toute la boucle ; seule la zone qui change est réécrite à chaque image.
ffmpeg -v error -framerate 20 -i "$work/boucle/%03d.png" -map_metadata -1 -loop 0 \
    -filter_complex "split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" "$work/barre.gif"

# Réécrites sans transparence ni métadonnées, seul le profil sRGB reste : fichiers bien plus légers, mêmes pixels.
for image in "$work"/*.png; do
    ffmpeg -v error -y -i "$image" -map_metadata -1 -vf sidedata=delete -pix_fmt rgb24 -pred mixed -compression_level 9 "docs/images/$(basename "$image")"
done
cp "$work/barre.gif" docs/images/
