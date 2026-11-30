#!/usr/bin/env bash
# Build and verify the index before the workflow assigns the release version tag.
set -euo pipefail
package=${PACKAGE:?Expected a package name}
version=${VERSION:?Expected a release version}
image="ghcr.io/${GITHUB_REPOSITORY,,}"

lookup_digest() {
    local ref=$1 result
    if result="$(docker buildx imagetools inspect "$ref" --format '{{json .Manifest}}' 2>&1)"; then
        jq -er '.digest | select(test("^sha256:[a-f0-9]{64}$"))' <<<"$result"
    elif [[ "$result" == *": not found" || "$result" == *"manifest unknown"* ]]; then
        return 0
    else
        printf '%s\n' "$result" >&2
        return 1
    fi
}

context="$(mktemp -d)"
trap 'rm -rf -- "$context"' EXIT
cp .github/container/tini.LICENSE "$context/"
for pair in amd64:x86_64 arm64:aarch64; do
    arch=${pair%%:*}
    archive="$package-$version-${pair#*:}-unknown-linux-musl"
    dir="$context/linux/$arch"
    mkdir -p "$dir"
    tar -xOzf "dist/$archive.tar.gz" "$archive/$package" >"$dir/epazote"
    chmod 0555 "$dir/epazote"
    bash .github/container/fetch-init.sh "$arch" "$dir/tini-static"
done

candidate="$image:sha-$GITHUB_SHA"
# Use the digest emitted by this build, including on retries.
export SOURCE_DATE_EPOCH
SOURCE_DATE_EPOCH="$(git show -s --format=%ct "$GITHUB_SHA")"
builder="docker.io/moby/buildkit:v0.35.1@sha256:7583a0667093d941826bcd1d2878d6a360dfd08a82c93e6d6a6f6cce78801e12"
docker buildx create --driver docker-container --driver-opt "image=$builder" --use
docker buildx build --platform linux/amd64,linux/arm64 \
    --file .github/container/Dockerfile --provenance=false --sbom=false \
    --build-arg BUILDKIT_MULTI_PLATFORM=1 --metadata-file "$context/build.json" \
    --label "org.opencontainers.image.source=https://github.com/$GITHUB_REPOSITORY" \
    --label "org.opencontainers.image.version=$version" \
    --label "org.opencontainers.image.revision=$GITHUB_SHA" \
    --annotation "index:org.opencontainers.image.source=https://github.com/$GITHUB_REPOSITORY" \
    --tag "$candidate" --output type=registry,oci-mediatypes=true,rewrite-timestamp=true "$context"
digest="$(jq -er '."containerimage.digest" | select(test("^sha256:[a-f0-9]{64}$"))' "$context/build.json")"
[[ "$(lookup_digest "$candidate")" == "$digest" ]] || {
    echo "The registry staging tag differs from the build digest." >&2
    exit 1
}
published="$(lookup_digest "$image:$version")"
if [[ -n "$published" && "$published" != "$digest" ]]; then
    echo "The $version tag already points to a different digest: $published." >&2
    exit 1
fi
publish=false
if [[ -z "$published" ]]; then publish=true; fi

ref="$image@$digest"
index="$(docker buildx imagetools inspect --raw "$ref")"
jq -e '
    .mediaType == "application/vnd.oci.image.index.v1+json" and
    ([.manifests[].platform | "\(.os)/\(.architecture)"] | sort == ["linux/amd64", "linux/arm64"])
' <<<"$index" >/dev/null
for arch in amd64 arm64; do
    child="$(jq -er --arg arch "$arch" '.manifests[] | select(.platform.architecture == $arch) | .digest' <<<"$index")"
    variant="$image@$child"
    docker pull --quiet --platform "linux/$arch" "$variant"
    docker image inspect --format '{{json .Config}}' "$variant" | jq -e --arg sha "$GITHUB_SHA" '
        .User == "65532:65532" and .Entrypoint == ["/sbin/tini-static", "--", "/usr/local/bin/epazote"] and
        .Labels["org.opencontainers.image.revision"] == $sha
    ' >/dev/null
    container="$(docker create --platform "linux/$arch" "$variant")"
    if ! docker cp "$container:/usr/local/bin/epazote" "$context/$arch"; then
        docker rm "$container" >/dev/null
        exit 1
    fi
    docker rm "$container" >/dev/null
    cmp "$context/$arch" "$context/linux/$arch/epazote"
    if [[ "$arch" == amd64 ]]; then
        bash .github/container/smoke-test.sh "$variant" "$version"
    fi
done
printf 'image=%s\ndigest=%s\npublish=%s\n' "$image" "$digest" "$publish" >>"$GITHUB_OUTPUT"
