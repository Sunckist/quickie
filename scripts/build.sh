#!/bin/sh
# Builds and signs build/Quickie.app.
# Usage: scripts/build.sh [release|debug]
#
# Signs with the certificate named by QUICKIE_SIGN_IDENTITY (default "Quickie Dev",
# created by scripts/create-dev-cert.sh). A stable signature keeps the Accessibility
# permission across rebuilds; without the certificate the app is signed ad hoc and
# the permission has to be granted again after every build.
set -eu

cd "$(dirname "$0")/.."

config="${1:-release}"
identity="${QUICKIE_SIGN_IDENTITY:-Quickie Dev}"
app="build/Quickie.app"

case "$config" in
    release) flags="-O -whole-module-optimization" ;;
    debug) flags="-Onone -g" ;;
    *) echo "unknown configuration: $config" >&2; exit 1 ;;
esac

rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/Info.plist"

# Build number from the commit count, and the commit itself, shown in About Quickie.
build_number=$(git rev-list --count HEAD 2>/dev/null || echo 0)
commit=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then commit="$commit-dirty"; fi
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :QuickieCommit string $commit" "$app/Contents/Info.plist"

# Module cache inside build/ so nothing is written to the system temp folders.
# shellcheck disable=SC2086
swiftc $flags \
    -swift-version 6 \
    -target "$(uname -m)-apple-macos14.0" \
    -module-cache-path build/ModuleCache \
    -o "$app/Contents/MacOS/Quickie" \
    Sources/Quickie/*.swift

if security find-identity -p codesigning | grep -q "\"$identity\""; then
    codesign --force --sign "$identity" "$app"
else
    echo "warning: certificate \"$identity\" not found, signing ad hoc" >&2
    codesign --force --sign - "$app"
fi

echo "built $app ($config)"
