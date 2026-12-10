#!/usr/bin/env bash
set -euo pipefail

addon="PartyForge"
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

version="$(sed -n 's/^## Version:[[:space:]]*//p' "$addon/$addon.toc" | tr -d '\r')"
[ -n "$version" ] || { echo "missing ## Version in $addon.toc" >&2; exit 1; }

mapfile -t files < <(lua scripts/package-files.lua "$addon")
files+=("$addon/LICENSE")

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

for file in "${files[@]}"; do
    if [ "$file" = "$addon/LICENSE" ]; then
        source="LICENSE"
    else
        source="$file"
    fi
    [ -f "$source" ] || { echo "listed file not found: $source" >&2; exit 1; }
    mkdir -p "$stage/$(dirname "$file")"
    cp "$source" "$stage/$file"
done

mkdir -p dist
archive="$root/dist/$addon-$version.zip"
rm -f "$archive"
(cd "$stage" && zip -q -X -r "$archive" "$addon")

expected="$(printf '%s\n' "${files[@]}" | sort)"
actual="$(unzip -Z1 "$archive" | grep -v '/$' | sort)"
if [ "$expected" != "$actual" ]; then
    echo "archive contents differ from allowlist" >&2
    diff <(echo "$expected") <(echo "$actual") >&2 || true
    exit 1
fi

echo "$archive"
