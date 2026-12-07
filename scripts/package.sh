#!/usr/bin/env bash
# Packages the app as build/Quickie.dmg: Quickie.app in a window with an arrow to a link to
# /Applications to drag it to. The window layout is written by dmgbuild (Tools/DMG/settings.py),
# without scripting Finder. The first run installs dmgbuild in build/venv.
#
# Run outside a sandbox: creating disk images needs the system's disk services.
#
# The app is signed with the self-signed "Quickie Dev" certificate (or ad hoc), not a Developer ID,
# so on other Macs Gatekeeper blocks the first start: allow it under System Settings > Privacy &
# Security > Open Anyway.
set -euo pipefail

cd "$(dirname "$0")/.."

VOLUME="Quickie"
STAGING="build/dmg"
DMG="build/Quickie.dmg"
WIDTH=600
HEIGHT=380

if [[ ! -x build/venv/bin/dmgbuild ]]; then
    python3 -m venv build/venv
    build/venv/bin/pip install --quiet --disable-pip-version-check dmgbuild
fi

scripts/build.sh release

rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
# ditto keeps the signature and resources intact.
ditto build/Quickie.app "$STAGING/Quickie.app"

swiftc -O -module-cache-path build/ModuleCache Tools/DMG/background.swift -o build/dmg-background
build/dmg-background "$STAGING/background.png" "$WIDTH" "$HEIGHT"

# dmgbuild writes the window layout into the image itself.
build/venv/bin/dmgbuild -s Tools/DMG/settings.py \
    -D app="$STAGING/Quickie.app" -D background="$STAGING/background.png" \
    "$VOLUME" "$DMG" >/dev/null
rm -rf "$STAGING"
echo "Packaged $DMG"
