#!/usr/bin/env bash
# Package an already built binary in the runtime image.
set -euo pipefail
arch=${1:?Expected amd64 or arm64}
binary=${2:?Expected a binary path}
image=${3:?Expected an image tag}
engine=${CONTAINER_ENGINE:-docker}
[[ "$arch" == amd64 || "$arch" == arm64 ]] || { echo "Unsupported architecture: $arch" >&2; exit 1; }
context="$(mktemp -d)"
trap 'rm -rf -- "$context"' EXIT
files="$(dirname "$0")"
mkdir -p "$context/linux/$arch"
install -m 0555 -- "$binary" "$context/linux/$arch/epazote"
cp "$files/tini.LICENSE" "$context/"
bash "$files/fetch-init.sh" "$arch" "$context/linux/$arch/tini-static"
"$engine" build --platform "linux/$arch" --build-arg "TARGETARCH=$arch" \
    --file "$files/Dockerfile" --tag "$image" "$context"
