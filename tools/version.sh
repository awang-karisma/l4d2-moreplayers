#!/usr/bin/env bash
# Print the plugin version from git: "1.2.3" on a tag v1.2.3, "1.2.3-4-gabcdef[-dirty]"
# after it, or "0.0.0-dev+<sha>[-dirty]" before the first tag.
set -euo pipefail
if desc="$(git describe --tags --dirty --match 'v[0-9]*' 2>/dev/null)"; then
    printf '%s\n' "${desc#v}"
elif sha="$(git rev-parse --short HEAD 2>/dev/null)"; then
    dirty=""
    git diff --quiet HEAD -- 2>/dev/null || dirty="-dirty"
    printf '0.0.0-dev+%s%s\n' "$sha" "$dirty"
else
    printf '0.0.0-dev\n'
fi
