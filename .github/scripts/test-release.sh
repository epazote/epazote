#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

expect_failure() {
    local output
    if output="$("$@" 2>&1)"; then
        printf 'Unexpected success: %s\n%s\n' "$*" "$output" >&2
        exit 1
    fi
}

tags=$'5.1.9\n5.2.1\n5.10.0-rc.1\nv99.0.0'
for version in 5.2.2 5.3.0 6.0.0; do
    bash .github/scripts/check-release-version.sh "$version" <<<"$tags"
done
for version in 5.2.1 5.2.3 5.4.0 5.3.1 7.0.0 05.3.0; do
    expect_failure bash .github/scripts/check-release-version.sh "$version" <<<"$tags"
done
bash .github/scripts/check-release-version.sh 0.1.0 </dev/null

fixture="$(mktemp -d)"
trap 'rm -rf -- "$fixture"' EXIT
export RELEASE_TEST_SHA=0123456789abcdef0123456789abcdef01234567
export RELEASE_TEST_LOG="$fixture/calls"
export RELEASE_TEST_CASE=pass
cat > "$fixture/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
    *workflows/build.yml/runs*)
        sha=$RELEASE_TEST_SHA
        if [[ "$RELEASE_TEST_CASE" == wrong-sha ]]; then sha=other; fi
        jq -nc --arg sha "$sha" '{workflow_runs:[{id:456,run_attempt:2,head_sha:$sha,head_branch:"develop",event:"push",status:"completed",html_url:"https://example.invalid/ci"}]}'
        ;;
    *attempts/2/jobs*)
        case "$RELEASE_TEST_CASE" in
            coverage) jobs='[{"name":"coverage / Coverage","status":"completed","conclusion":"failure"}]' ;;
            unrelated) jobs='[{"name":"Build","status":"completed","conclusion":"success"}]' ;;
            failed) jobs='[{"name":"CI OK","status":"completed","conclusion":"failure"}]' ;;
            *) jobs='[{"name":"CI OK","status":"completed","conclusion":"success"}]' ;;
        esac
        printf '[{"jobs":%s}]\n' "$jobs"
        ;;
    *attempts/1/jobs*)
        printf '[{"jobs":[{"name":"CI OK","status":"completed","conclusion":"success"}]}]\n'
        ;;
    *workflows/release.yml/dispatches*)
        [[ "$*" == *'X-GitHub-Api-Version: 2026-03-10'* ]]
        [[ "$*" == *"inputs[expected_sha]=$RELEASE_TEST_SHA"* ]]
        echo dispatch >> "$RELEASE_TEST_LOG"
        if [[ "$RELEASE_TEST_CASE" == no-id ]]; then echo '{}'; else echo '{"workflow_run_id":123}'; fi
        ;;
    'run watch 123 --repo github.com/epazote/epazote --exit-status')
        echo watch >> "$RELEASE_TEST_LOG"
        [[ "$RELEASE_TEST_CASE" != release-failed ]]
        ;;
    *) echo "Unexpected gh arguments: $*" >&2; exit 2 ;;
esac
SH
cat > "$fixture/git" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
    'rev-parse --show-toplevel') pwd ;;
    'remote get-url origin'|'remote get-url --push --all origin') echo git@github.com:epazote/epazote.git ;;
    'fetch --quiet origin refs/heads/develop') ;;
    'rev-parse FETCH_HEAD') echo "$RELEASE_TEST_SHA" ;;
    "push origin $RELEASE_TEST_SHA:refs/heads/main") echo push >> "$RELEASE_TEST_LOG" ;;
    *) echo "Unexpected git arguments: $*" >&2; exit 2 ;;
esac
SH
chmod +x "$fixture/gh" "$fixture/git"
export PATH="$fixture:$PATH"

for scenario in pass coverage; do
    RELEASE_TEST_CASE=$scenario bash .github/scripts/ci-ok-status.sh epazote/epazote "$RELEASE_TEST_SHA"
done
for scenario in failed unrelated wrong-sha; do
    export RELEASE_TEST_CASE=$scenario
    expect_failure bash .github/scripts/ci-ok-status.sh epazote/epazote "$RELEASE_TEST_SHA"
done

for scenario in failed no-id release-failed; do
    export RELEASE_TEST_CASE=$scenario
    : > "$RELEASE_TEST_LOG"
    expect_failure bash .github/scripts/release-develop.sh
    if grep -Fxq push "$RELEASE_TEST_LOG"; then
        echo "Advanced main after a failed release: $scenario" >&2
        exit 1
    fi
done
: > "$RELEASE_TEST_LOG"
RELEASE_TEST_CASE=pass bash .github/scripts/release-develop.sh
[[ "$(cat "$RELEASE_TEST_LOG")" == $'dispatch\nwatch\npush' ]]
echo 'Release version, CI gate, and dispatch checks passed.'
