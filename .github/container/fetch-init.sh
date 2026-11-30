#!/usr/bin/env bash
set -euo pipefail

arch=${1:?Expected amd64 or arm64}
output=${2:?Expected a destination path}
case "$arch" in
    amd64) alpine_arch=x86_64; sha=5b1a0c8623715edc5f32c1cf69256d9de9752f25e3da7a268e14ec81b6db24e9 ;;
    arm64) alpine_arch=aarch64; sha=1cab1e98b70661fb92f53309f2dd7c2526c615eca9a1f57badc86b66f90607bc ;;
    *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
esac

archive="$(mktemp)"
trap 'rm -f -- "$archive"' EXIT
url="https://dl-cdn.alpinelinux.org/alpine/v3.24/community/$alpine_arch/tini-static-0.19.0-r3.apk"
curl -fsSL --retry 3 --max-time 30 --output "$archive" "$url"
printf '%s  %s\n' "$sha" "$archive" | sha256sum --check --status
tar -ixOzf "$archive" sbin/tini-static > "$output"
chmod 0555 "$output"
