#!/bin/sh
# Prints the attributes and actions of the element behind a label.
# Usage: scripts/inspect.sh <bundle id> [label]   (without a label: list all labeled elements)
#        scripts/inspect.sh --mouse               (after 3 s: the element under the mouse pointer)
#
# Runs through `open`, so it uses Quickie's own Accessibility access instead of the terminal's.
set -eu
out="$(mktemp)"
trap 'rm -f "$out"' EXIT
open -n -W --stdout "$out" --stderr "$out" "$(dirname "$0")/../build/Quickie.app" --args --inspect "$@"
cat "$out"
