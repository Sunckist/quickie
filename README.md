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

## Package

```sh
scripts/package.sh   # build/Quickie.dmg, with a link to Applications to drag the app to
```

Run it outside a sandbox: creating disk images needs the system's disk services. The first run
installs [dmgbuild](https://github.com/dmgbuild/dmgbuild) in `build/venv`, which writes the
window layout into the image. The app is signed with the self-signed certificate, not a Developer
ID, so on other Macs Gatekeeper blocks the first start: allow it under System Settings → Privacy &
Security → Open Anyway.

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
