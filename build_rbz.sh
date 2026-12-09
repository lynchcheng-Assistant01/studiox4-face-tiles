#!/bin/bash
# StudioX4 面磁磚分割 — 打包成 .rbz（就是改副檔名的 zip）
# 用法：./build_rbz.sh        產物在 dist/
set -euo pipefail
cd "$(dirname "$0")"
VER=$(grep -oE "VERSION[[:space:]]*=[[:space:]]*'[0-9.]+'" studiox4_face_tiles/main.rb | head -1 | grep -oE "[0-9]+\.[0-9]+\.[0-9]+")
[ -n "$VER" ] || { echo "抓不到 VERSION，檢查 studiox4_face_tiles/main.rb" >&2; exit 1; }
OUT="$PWD/dist/X4面磁磚分割系統_v${VER}.rbz"
mkdir -p dist
STAGING=$(mktemp -d "${TMPDIR:-/tmp}/studiox4-face-tiles.XXXXXX")
trap 'rm -rf "$STAGING"' EXIT
mkdir "$STAGING/studiox4_face_tiles"
cp studiox4_face_tiles.rb "$STAGING/"
cp studiox4_face_tiles/*.rb studiox4_face_tiles/catalog.svg studiox4_face_tiles/catalog_*.png LICENSE.txt "$STAGING/studiox4_face_tiles/"
mkdir "$STAGING/studiox4_face_tiles/icons"
cp studiox4_face_tiles/icons/*.png studiox4_face_tiles/icons/*.svg "$STAGING/studiox4_face_tiles/icons/"
(
  cd "$STAGING"
  zip -r -X -q extension.rbz studiox4_face_tiles.rb studiox4_face_tiles
)
[ -e "$OUT" ] && mv "$OUT" "dist/$(basename "$OUT" .rbz)_$(date +%Y%m%d%H%M%S).rbz.bak"
mv "$STAGING/extension.rbz" "$OUT"
echo "$OUT"
unzip -l "$OUT"
