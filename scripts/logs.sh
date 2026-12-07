#!/bin/sh
# Shows Quickie's log of the last two minutes, including the timings of each activation.
# Usage: scripts/logs.sh [-f]   (-f follows the log until interrupted)
predicate='subsystem == "com.github.sunckist.quickie"'
if [ "${1:-}" = "-f" ]; then
    exec log stream --level info --style compact --predicate "$predicate"
fi
exec log show --last 2m --info --style compact --predicate "$predicate"
