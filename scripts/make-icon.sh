#!/bin/sh
# Draws the app icon with scripts/icon.swift and writes Resources/AppIcon.icns.
set -eu

cd "$(dirname "$0")/.."
mkdir -p build
swiftc -module-cache-path build/ModuleCache -o build/make-icon scripts/icon.swift
build/make-icon Resources/AppIcon.icns
echo "wrote Resources/AppIcon.icns"
