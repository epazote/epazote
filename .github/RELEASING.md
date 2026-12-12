# Releasing Epazote

Epazote uses `just release`: one manually dispatched
[release.yml](workflows/release.yml), shared [local actions](actions),
and the operator's [.justfile](../.justfile) recipe. The released commit is exactly the
commit that passed `CI OK`; all uploaded files are built in that release run.
GitHub release notes use the matching version section in [CHANGELOG.md](../CHANGELOG.md).

## Release contract

- Release only `develop` at the dispatched candidate SHA. `origin/main` must be
  an ancestor of that commit. Each version must be the next patch, minor, or
  major above the highest stable tag. After `5.2.1`, the allowed versions are
  `5.2.2`, `5.3.0`, and `6.0.0`.
- The `develop` push at that exact SHA must have a completed `CI OK` job.
  It aggregates tests, the security audit, all four builds, Linux packaging and
  container smoke tests, and the crate package and dry run. Coverage is non-gating.
- The guard resolves Rust stable once to an exact version. Every Rust release job
  uses it, including failed-job reruns. Notes record the source SHA and compiler.
- No release job restores caches, including registry sources or packager executables.
  Packaging tools are pinned and installed with `--locked`. Binaries use default
  features: telemetry is not compiled in. Optional telemetry remains opt-in.
- Upload all assets to a draft before publishing it. Publishing creates the version
  tag at the tested SHA, after every build and crate check passes. Never move tags.
- Verify draft asset digests before publishing. Verify the public tag and
  downloaded bytes before publishing to crates.io and GHCR. These publishers
  run independently after the GitHub release is verified.
- Commits must be signed. The lightweight tag GitHub creates is **unsigned**.

## Daily release

Install Bash, Git, Just, jq, and Cargo Edit. Authenticate `gh` for the release
repository and configure a Git signing key recognized by GitHub. Both `origin`
URLs must point to the same GitHub.com repository.

1. Contributions and dependency updates land on `sandbox`. Add release notes
   under `## Unreleased` at the top of the changelog.
2. Make the signed version bump the last release-preparation commit on a clean
   `sandbox` checkout.

   ```sh
   just bump-minor           # 5.3.0 from 5.2.1
   # just bump               # patch
   # just bump-major         # major
   candidate=$(git rev-parse HEAD)
   git push origin "$candidate:refs/heads/sandbox"
   ```

   Each recipe tests the current checkout, then bumps the version in a temporary
   worktree. It checks the fetched tags, updates the lockfile and the Kubernetes
   example image tag, and dates the changelog entry in UTC. If there are no
   pending notes, it adds a dependency update entry. Once the candidate passes
   tests, the recipe signs the commit and fast-forwards the local branch.
3. Wait for `CI OK` on `sandbox`, then push that exact SHA to `develop` with
   `git push origin "$candidate:refs/heads/develop"`. A rebase or squash creates
   a new SHA that needs fresh CI.
4. Wait for `CI OK` on the `develop` push and run `just release` when ready to
   publish. The recipe checks the exact SHA's develop gate, then reuses an
   existing Release run or dispatches with `expected_sha` and follows the run ID
   returned by GitHub. After the release succeeds it checks `CI OK` again and
   fast-forwards `main` to the same SHA.

Keep `develop` and `main` fast-forward only. The workflow never pushes `main`;
protected-branch updates use the operator's credentials after the final gate.

## Job graph and files

```text
guard ──► build[4 targets] ──┐                 ┌─► publish crate
      └─► crate ────────────┴─► release ─────┤
                                               └─► publish image
```

- **guard:** branch and expected SHA, next allowed version, main ancestry, develop CI gate;
  resolve the release compiler once.
- **build:** Linux x86_64 on `ubuntu-latest`, Linux ARM64 on `ubuntu-24.04-arm`, and
  both Darwin architectures on `macos-latest`. Linux binaries run `--version` and
  must report the manifest version (Epazote also reports a git hash). macOS x86_64
  may cross-compile on ARM; both macOS binaries are not necessarily executable on
  that runner. Both Linux legs strip and validate RPM/DEB metadata, payload paths,
  permissions, and Debian scripts without installing packages. They run the
  container smoke test on their native architecture.
- **crate:** `cargo package --locked` and `cargo publish --dry-run --locked`;
  upload the exact `.crate` as a release asset.
- **release:** enforce the nine-file set, generate `SHA256SUMS`, attest all ten files,
  generate notes, create/upload the draft, publish, and verify tag/assets/bytes.
- **publish:** use Trusted Publishing and `cargo publish --locked --no-verify`.
  Compare the crate checksum on crates.io with the verified release asset.
- **image:** build the GHCR index from the two Linux release archives, check both
  platforms and binary contents, attest the index, then assign the version tag.
  The Container image job summary records the pinned `ghcr.io/epazote/epazote@sha256:…`
  reference for deployment. Container images use the default feature set.

For `${VERSION}`, exactly these nine files exist before checksums:

```text
epazote-${VERSION}-x86_64-unknown-linux-musl.tar.gz
epazote-${VERSION}-aarch64-unknown-linux-musl.tar.gz
epazote-${VERSION}-x86_64-apple-darwin.tar.gz
epazote-${VERSION}-aarch64-apple-darwin.tar.gz
epazote-${VERSION}-1.x86_64.rpm
epazote-${VERSION}-1.aarch64.rpm
epazote_${VERSION}-1_amd64.deb
epazote_${VERSION}-1_arm64.deb
epazote-${VERSION}.crate
```

`SHA256SUMS` covers those nine files; the uploaded asset set is exactly **ten**.
Provenance covers `dist/*`, including `SHA256SUMS`; attestations are not extra named
assets in that set. GitHub's automatic source archives are not uploaded assets.
Each tarball contains `epazote-${VERSION}-${TARGET}/epazote`.
RPM and DEB preserve `/usr/bin/epazote` (0755),
`/etc/systemd/system/epazote.service` (0644), and
`/etc/epazote/epazote.env` (0640). Only Debian has service lifecycle scripts;
no active `epazote.yml` is packaged.

## Recovery

Read the refusal before retrying. Wrong branch/version, existing or lower tag,
main ancestry, and absent successful exact-SHA `CI OK` all block the guard.

Run `just release` again after a transient external failure. It retries the failed
jobs once on the original run for the current `develop` commit. For a tagged
release, it identifies the publishing run from the release notes. Successful
jobs keep their outputs, including the guard's resolved compiler. A rerun may replace its own
incomplete draft and re-verifies any published release. An existing crates.io
version must have the verified checksum. Re-running the guard rejects an already
tagged version. Review and remove an abandoned draft from a different run before
starting a replacement run.

Before publication, fix source on `sandbox`, run CI, promote the exact green SHA,
and dispatch again. After a tag is public, any source fix needs a **new version**;
never delete/move the tag or replace public assets. GitHub can be public even if
verification or crates.io subsequently fails: rerun the failed job, not the guard.
If recovery produces different bytes, asset verification must fail rather than
silently replacing the published release.

If `just release` stops before advancing `main`, run it again while `develop`
still points at the candidate. It follows an active run or reuses a successful
one, checks `CI OK`, and advances `main` to the released SHA.

## Maintainer settings and first rollout

These are required maintainer actions, not settings applied by this change:

- Ensure `release.yml` exists on the **actual default branch** before first dispatch.
  Bootstrap by advancing it to the green integration commit through the approved
  repository process. GitHub cannot dispatch a workflow absent from that branch.
- Protect `main`: require `CI OK`, signed commits and linear history; disallow force
  pushes and deletion. Allow the designated operator to fast-forward it. A mandatory
  PR-only rule without an appropriate exception conflicts with this recipe.
- Protect `develop` against force pushes/deletion and use signed, linear promotions.
- Protect version tags against update/deletion while permitting creation.
- Keep default workflow permissions read-only; jobs request additional permissions
  explicitly. Checkouts do not persist credentials. Remote actions are full-SHA
  pinned with version comments; weekly Dependabot updates target `sandbox`.
- Configure the existing crates.io **epazote** crate's Trusted Publisher for owner
  **epazote**, repository **epazote**, workflow **release.yml**. There is no stored
  token fallback. Retire the old `CRATES_TOKEN` after this configuration is confirmed.
- GHCR publication uses the repository's `GITHUB_TOKEN`. After the first publish,
  set the package to public for the Kubernetes example or configure Kubernetes
  with a registry pull secret.
- No environment is required by this workflow. If repository policy adds one, allow
  `develop` and match its identity in the Trusted Publisher configuration.
- Confirm repository support/policy for provenance attestations and immutable
  releases. Do not silently drop the provenance guarantee if unavailable.

## Verification and limits

Download the desired assets and `SHA256SUMS` from
[epazote/epazote releases](https://github.com/epazote/epazote/releases), then:

```sh
sha256sum --check --ignore-missing SHA256SUMS
gh attestation verify <file> \
  --repo epazote/epazote \
  --signer-workflow epazote/epazote/.github/workflows/release.yml \
  --source-ref refs/heads/develop
gh attestation verify oci://ghcr.io/epazote/epazote@sha256:<index-digest> \
  --repo epazote/epazote \
  --signer-workflow epazote/epazote/.github/workflows/release.yml \
  --source-ref refs/heads/develop
```

On Linux, build the local Podman index with `just image` after building release binaries
for `x86_64-unknown-linux-musl` and `aarch64-unknown-linux-musl` with the
appropriate native or cross C toolchain. The local tag is `localhost/epazote:local`.

The checksum command checks downloaded files; provenance binds a file to the
workflow identity. Release notes identify the compiler. Stable CI and release can
resolve different compilers; the exact version is fixed within the release run,
not necessarily shared with the preceding CI run. Locked dependencies, a fixed
compiler, and no restored release caches do **not** promise byte-for-byte
reproducibility across independent rebuilds.

Before merging workflow/dependency changes, run formatting, locked all-target /
all-feature check, strict Clippy and tests, a locked default release build, YAML
validation (including composite actions), `just --list`, `just --show release`,
and locked package list/package/publish dry-run checks. On an uncommitted checkout,
local `--allow-dirty` packaging checks are weaker evidence than clean CI; do not
add that flag to CI. Inspect packaged `contrib` assets and build metadata inputs.
Native Linux packaging and both Darwin builds must also pass CI. Never install
validation packages: Debian scripts can enable/start services.

Local linting and decision fixtures cannot prove live OIDC exchange, GitHub draft
publication/tag behavior, or published-asset redownload verification. Validate those
at rollout; no Epazote failure-injection exercise is claimed here.
