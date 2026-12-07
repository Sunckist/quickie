# quickie
Homerow-inspired overlay of shortcuts for everything clickable on the screen. MacOS only. 

## Build

Requires the Xcode Command Line Tools and macOS 14 or later.

```sh
scripts/create-dev-cert.sh   # once: self-signed certificate "Quickie Dev"
scripts/build.sh             # builds and signs build/Quickie.app
open build/Quickie.app
```

Quickie needs Accessibility access (System Settings → Privacy & Security → Accessibility).
Signing with the same certificate keeps that permission across rebuilds.
