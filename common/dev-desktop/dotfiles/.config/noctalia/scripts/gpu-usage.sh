#!/usr/bin/env bash
# The GPU time that the user's programs have used, for drivers that report it: a line of
# "<driver>/<client> <engine> <nanoseconds>" for each program and engine.
# https://docs.kernel.org/gpu/drm-usage-stats.html
find /proc/[0-9]*/fd -maxdepth 1 -lname '/dev/dri/*' 2>/dev/null |
  sed 's|/fd/|/fdinfo/|' |
  xargs -r awk '
    $1 == "drm-driver:" { driver = $2 }
    $1 == "drm-client-id:" { client = $2 }
    $1 ~ /^drm-engine-/ && $1 !~ /^drm-engine-capacity-/ {
      key = driver "/" client " " substr($1, 12, length($1) - 12)
      # A program can have the same client open more than once.
      if (!(key in busy) || $2 > busy[key]) busy[key] = $2
    }
    END { for (key in busy) print key, busy[key] }
  ' 2>/dev/null
