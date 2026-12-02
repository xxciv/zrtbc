#!/usr/bin/env bash
# Extract dbc, maps, Cameras, vmaps and mmaps from a 2.4.3 (8606) client into the server's DataDir,
# without questions. It runs upstream's contrib/extractor_scripts/ExtractResources.sh in its
# "extract everything" mode ("a"), with the extractors the build installed in bin/tools
# (BUILD_EXTRACTORS=ON, the default in install.sh).
#
#   ./extract_client_data.sh <client-folder> <server-prefix> [<source-dir>]
#
# <client-folder> has Data/ (and WoW.exe) in it; <server-prefix> is CMAKE_INSTALL_PREFIX
# (default layout: ~/tbc/server); <source-dir> is the mangos-tbc checkout (default: the
# "source" folder next to <server-prefix>). The output goes to <server-prefix>/data.
# Movement maps (mmaps) take hours; run this inside tmux. Set THREADS to limit the threads
# MoveMapGen uses (default: all).
set -euo pipefail

CLIENT=$(realpath "${1:?usage: extract_client_data.sh <client-folder> <server-prefix> [<source-dir>]}")
PREFIX=$(realpath "${2:?usage: extract_client_data.sh <client-folder> <server-prefix> [<source-dir>]}")
SRC=$(realpath "${3:-$PREFIX/../source}")
OUT="$PREFIX/data"
TOOLS="$PREFIX/bin/tools"
SCRIPTS="$SRC/contrib/extractor_scripts"

[ -d "$CLIENT/Data" ] || { echo "error: $CLIENT has no Data folder (mind the capital D)" >&2; exit 1; }
for b in ad vmap_extractor vmap_assembler MoveMapGen; do
    [ -x "$TOOLS/$b" ] || { echo "error: $TOOLS/$b is missing; build with -DBUILD_EXTRACTORS=ON" >&2; exit 1; }
done
[ -f "$SCRIPTS/ExtractResources.sh" ] || { echo "error: $SCRIPTS/ExtractResources.sh not found; pass the mangos-tbc checkout as <source-dir>" >&2; exit 1; }

# A 2.4.3 client has its patches in Data/patch*.MPQ and the locale in Data/<locale>/.
if ! ls "$CLIENT"/Data/*/locale-*.MPQ >/dev/null 2>&1; then
    echo "warning: no Data/<locale>/locale-*.MPQ found; is this a 2.4.3 client?" >&2
fi

# ExtractResources.sh runs the binaries from its own folder and MoveMapGen.sh, config.json and
# offmesh.txt from the current folder, so gather everything in one work folder.
mkdir -p "$OUT"
work=$(mktemp -d "$OUT/.extract.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$TOOLS"/ad "$TOOLS"/vmap_extractor "$TOOLS"/vmap_assembler "$TOOLS"/MoveMapGen "$work/"
cp "$SCRIPTS"/ExtractResources.sh "$SCRIPTS"/MoveMapGen.sh "$SCRIPTS"/config.json "$SCRIPTS"/offmesh.txt "$work/"
if [ -n "${THREADS:-}" ]; then
    # "a" mode uses all threads; pass a number through to MoveMapGen.sh instead
    sed -i 's/^  NUM_THREAD="all"$/  NUM_THREAD="'"$THREADS"'"/' "$work/ExtractResources.sh"
fi

cd "$work"
bash ./ExtractResources.sh a "$CLIENT" "$OUT"

rm -rf "$OUT/Buildings"    # only an intermediate step for vmaps
echo
du -sh "$OUT"/{dbc,maps,Cameras,vmaps,mmaps} 2>/dev/null || true
echo "Done: client data is in $OUT (mangosd.conf's DataDir)."
