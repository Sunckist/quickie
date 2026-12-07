#!/bin/sh
# Prints the attributes and actions of the element behind a label.
# Usage: scripts/inspect.sh <bundle id> <label>
exec "$(dirname "$0")/../build/Quickie.app/Contents/MacOS/Quickie" --inspect "$@"
