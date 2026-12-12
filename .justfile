export RELEASE_BUMP_BRANCH := "sandbox"
export RELEASE_BUMP_FILES := "CHANGELOG.md\ncontrib/kubernetes/epazote.yml"

import ".justfiles/release.just"

test: build-bin clippy fmt
  bash .github/scripts/test-release.sh
  bash .github/scripts/test-release-bump.sh
  cargo test --locked --all-features

build-bin:
  cargo build --locked --bins

clippy:
  cargo clippy --locked --all-targets --all-features -- -D warnings

fmt:
  cargo fmt --all -- --check

coverage:
  cargo llvm-cov --all-features --workspace

# Release the tested develop commit and fast-forward main
release:
    @bash .github/scripts/release-develop.sh

# Package the two prebuilt Linux musl binaries into a local Podman image index
image tag="localhost/epazote:local":
    @bash .github/container/build-local.sh {{quote(tag)}}

_release-bump-metadata version:
    #!/usr/bin/env bash
    set -euo pipefail
    bash .github/scripts/changelog.sh release {{quote(version)}}
    manifest=contrib/kubernetes/epazote.yml
    updated="$(awk -v version={{quote(version)}} '
        /^[[:space:]]+image: ghcr\.io\/epazote\/epazote:/ {
            sub(/:[^[:space:]:]+$/, ":" version)
            image_count++
        }
        { print }
        END { exit image_count != 1 }
    ' "$manifest")"
    printf '%s\n' "$updated" > "$manifest"
