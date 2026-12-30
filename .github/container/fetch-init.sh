#!/usr/bin/env bash
set -euo pipefail

arch=${1:?Expected amd64 or arm64}
output=${2:?Expected a destination path}
case "$arch" in
    amd64) alpine_arch=x86_64; sha=3ad9aa0054e63cb46298f00ccfd64cf119d64e98e31741fb61dacb9cbf83e46d ;;
    arm64) alpine_arch=aarch64; sha=b29dc36856bd29978f00f8991e31241fe4cbb129a07afbe31c2344a07c34a64c ;;
    *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
esac

archive="$(mktemp)"
trap 'rm -f -- "$archive"' EXIT
url="https://dl-cdn.alpinelinux.org/alpine/v3.25/community/$alpine_arch/tini-static-0.19.0-r3.apk"
curl -fsSL --retry 3 --max-time 30 --output "$archive" "$url"
printf '%s  %s\n' "$sha" "$archive" | sha256sum --check --status
tar -ixOzf "$archive" sbin/tini-static > "$output"
chmod 0555 "$output"
