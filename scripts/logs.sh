#!/bin/sh
# Follows Quickie's log, including the timings of each activation.
exec log stream --level info --style compact --predicate 'subsystem == "com.github.sunckist.quickie"'
