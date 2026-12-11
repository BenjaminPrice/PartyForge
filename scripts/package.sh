#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

version="$(sed -n 's/^## Version:[[:space:]]*//p' PartyForge/PartyForge.toc | tr -d '\r')"
[ -n "$version" ] || { echo "missing ## Version in PartyForge.toc" >&2; exit 1; }

addon_files() {
    local addon="$1"
    lua scripts/package-files.lua "$addon"
    echo "$addon/LICENSE"
    if [ "$addon" = "PartyForge_Diagnostics" ]; then
        echo "$addon/TESTING.md"
    fi
}

source_for() {
    case "$1" in
        */LICENSE) echo "LICENSE" ;;
        *) echo "$1" ;;
    esac
}

build_archive() {
    local name="$1"
    shift
    local files=()
    local addon
    for addon in "$@"; do
        mapfile -t -O "${#files[@]}" files < <(addon_files "$addon")
    done

    local stage
    stage="$(mktemp -d)"
    local file source
    for file in "${files[@]}"; do
        source="$(source_for "$file")"
        [ -f "$source" ] || { echo "listed file not found: $source" >&2; rm -rf "$stage"; exit 1; }
        mkdir -p "$stage/$(dirname "$file")"
        cp "$source" "$stage/$file"
    done

    mkdir -p dist
    local archive="$root/dist/$name-$version.zip"
    rm -f "$archive"
    (cd "$stage" && zip -q -X -r "$archive" "$@")
    rm -rf "$stage"

    local expected actual
    expected="$(printf '%s\n' "${files[@]}" | sort)"
    actual="$(unzip -Z1 "$archive" | grep -v '/$' | sort)"
    if [ "$expected" != "$actual" ]; then
        echo "archive contents differ from allowlist: $archive" >&2
        diff <(echo "$expected") <(echo "$actual") >&2 || true
        exit 1
    fi
    echo "$archive"
}

build_archive PartyForge PartyForge
build_archive PartyForge-testers PartyForge PartyForge_Diagnostics
