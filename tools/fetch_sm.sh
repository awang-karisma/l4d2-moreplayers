#!/usr/bin/env bash
# Download and unpack the pinned SourceMod Linux snapshot into .cache/sourcemod/,
# then print the path of the unpacked tree (the directory containing addons/).
#
#   SM_BRANCH  release branch to resolve the latest snapshot from (default 1.12)
#   SM_URL     exact tarball URL; overrides SM_BRANCH (use for reproducible releases)
#   CACHE_DIR  cache root (default .cache/sourcemod)
#
# Resolution matches the l4d2server Dockerfile:
#   https://sm.alliedmods.net/smdrop/$SM_BRANCH/sourcemod-latest-linux → file name → tarball.
set -euo pipefail

SM_BRANCH="${SM_BRANCH:-1.12}"
CACHE_DIR="${CACHE_DIR:-.cache/sourcemod}"
mkdir -p "$CACHE_DIR"

if [[ -z "${SM_URL:-}" ]]; then
    latest_file="$CACHE_DIR/latest-$SM_BRANCH"
    # Re-resolve at most once a day; offline builds keep using the cached name.
    if [[ ! -s "$latest_file" ]] || [[ -n "$(find "$latest_file" -mmin +1440 2>/dev/null)" ]]; then
        if name="$(curl -fsSL --max-time 30 "https://sm.alliedmods.net/smdrop/$SM_BRANCH/sourcemod-latest-linux")"; then
            printf '%s\n' "$name" > "$latest_file"
        elif [[ ! -s "$latest_file" ]]; then
            echo "fetch_sm: cannot resolve the latest SourceMod $SM_BRANCH build" >&2
            exit 1
        fi
    fi
    name="$(tr -d '[:space:]' < "$latest_file")"
    SM_URL="https://sm.alliedmods.net/smdrop/$SM_BRANCH/$name"
fi

name="$(basename "$SM_URL")"
case "$name" in
    sourcemod-*-linux.tar.gz) ;;
    *) echo "fetch_sm: unexpected tarball name: $name" >&2; exit 1 ;;
esac

dest="$CACHE_DIR/${name%.tar.gz}"
if [[ ! -x "$dest/addons/sourcemod/scripting/spcomp" ]]; then
    tarball="$CACHE_DIR/$name"
    if [[ ! -s "$tarball" ]]; then
        curl -fsSL --max-time 300 -o "$tarball.part" "$SM_URL"
        mv "$tarball.part" "$tarball"
    fi
    rm -rf "$dest.tmp"
    mkdir -p "$dest.tmp"
    tar -xzf "$tarball" -C "$dest.tmp" addons/sourcemod/scripting/spcomp addons/sourcemod/scripting/spcomp64 addons/sourcemod/scripting/include 2>/dev/null \
        || tar -xzf "$tarball" -C "$dest.tmp" addons/sourcemod/scripting
    rm -rf "$dest"
    mv "$dest.tmp" "$dest"
fi

printf '%s\n' "$dest"
