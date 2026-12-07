#!/bin/sh
# Builds and runs the tests: the app's sources, without main.swift, compiled with Tests/*.swift.
# XCTest and Swift Testing need a full Xcode, so the tests use their own small runner (Tests/main.swift).
set -eu

cd "$(dirname "$0")/.."
mkdir -p build
# shellcheck disable=SC2046
swiftc -Onone -g \
    -swift-version 6 \
    -target "$(uname -m)-apple-macos14.0" \
    -module-cache-path build/ModuleCache \
    -o build/QuickieTests \
    $(ls Sources/Quickie/*.swift | grep -v '/main.swift$') Tests/*.swift
build/QuickieTests
