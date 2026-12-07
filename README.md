# quickie
Homerow-inspired overlay of shortcuts for everything clickable on the screen. MacOS only. 

## Build

Requires the Xcode Command Line Tools and macOS 14 or later.

```sh
scripts/create-dev-cert.sh   # once: self-signed certificate "Quickie Dev"
scripts/build.sh             # builds and signs build/Quickie.app
open build/Quickie.app
scripts/restart.sh           # quits a running Quickie and opens the new build
scripts/make-icon.sh         # redraws Resources/AppIcon.icns from scripts/icon.swift
```

Quickie needs Accessibility access (System Settings → Privacy & Security → Accessibility).
Signing with the same certificate keeps that permission across rebuilds.

## Test

```sh
scripts/test.sh
```

Compiles the app's sources with `Tests/` into `build/QuickieTests` and runs it. The tests use their
own small runner, since XCTest needs a full Xcode.

## Measure

```sh
scripts/logs.sh   # timings of recent activations of the overlay (-f to follow)
build/Quickie.app/Contents/MacOS/Quickie --bench com.apple.finder 10
```

`--bench` walks the focused window of a running app and prints the time of each walk.

```sh
scripts/inspect.sh com.jetbrains.intellij SR
```

`inspect.sh` prints the attributes and actions of the element behind a label, to see why it is labeled.
It runs through Quickie's own Accessibility access; `--bench` needs it for the terminal.
