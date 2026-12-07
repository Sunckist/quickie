#!/bin/sh
# Quits a running Quickie, waits for it to exit, and opens build/Quickie.app.
set -eu

cd "$(dirname "$0")/.."

if pkill -x Quickie; then
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -xq Quickie || break
        sleep 0.2
    done
fi

open build/Quickie.app
