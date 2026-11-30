#!/usr/bin/env bash
set -euo pipefail

image=${1:?Expected a local image tag}
[[ "$image" == localhost/* ]] || { echo "Use a localhost image name." >&2; exit 1; }
target_dir="$(cargo metadata --locked --no-deps --format-version 1 | jq -er .target_directory)"
amd64="$target_dir/x86_64-unknown-linux-musl/release/epazote"
arm64="$target_dir/aarch64-unknown-linux-musl/release/epazote"
for binary in "$amd64" "$arm64"; do
    [[ -x "$binary" ]] || { echo "Build $binary before creating the image index." >&2; exit 1; }
done

export CONTAINER_ENGINE=podman
for arch in amd64 arm64; do
    if [[ "$arch" == amd64 ]]; then binary=$amd64; else binary=$arm64; fi
    bash .github/container/build-native.sh "$arch" "$binary" "$image-$arch"
done
if podman manifest exists "$image"; then
    podman manifest rm "$image"
fi
podman manifest create "$image" "$image-amd64" "$image-arm64"
podman manifest inspect "$image" | jq -e '
    [.manifests[].platform | "\(.os)/\(.architecture)"] | sort == ["linux/amd64", "linux/arm64"]
' >/dev/null
printf 'Built %s for linux/amd64 and linux/arm64.\n' "$image"
