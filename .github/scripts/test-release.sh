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
            final-gate)
                if grep -Fxq watch "$RELEASE_TEST_LOG"; then
                    jobs='[{"name":"CI OK","status":"completed","conclusion":"failure"}]'
                else
                    jobs='[{"name":"CI OK","status":"completed","conclusion":"success"}]'
                fi
                ;;
            *) jobs='[{"name":"CI OK","status":"completed","conclusion":"success"}]' ;;
        esac
        printf '[{"jobs":%s}]\n' "$jobs"
        ;;
    *attempts/1/jobs*)
        printf '[{"jobs":[{"name":"CI OK","status":"completed","conclusion":"success"}]}]\n'
        ;;
    *workflows/release.yml/runs*)
        [[ "$*" == *"head_sha=$RELEASE_TEST_SHA"* ]]
        case "$RELEASE_TEST_CASE" in
            succeeded) status=completed conclusion=success id=123 ;;
            active) status=in_progress conclusion=null id=123 ;;
            retry|retry-fails|publisher) status=completed conclusion=failure id=123 ;;
            published) status=completed conclusion=failure id=321 ;;
            partial) echo '[{"total_count":2,"workflow_runs":[]}]'; exit 0 ;;
            *) echo '[{"workflow_runs":[]}]'; exit 0 ;;
        esac
        jq -nc --arg sha "$RELEASE_TEST_SHA" --arg status "$status" --arg conclusion "$conclusion" --argjson id "$id" \
            '[{workflow_runs:[{id:$id,head_sha:$sha,head_branch:"develop",status:$status,conclusion:$conclusion,run_attempt:1}]}]'
        ;;
    *'/releases/tags/5.3.1 --jq .body') echo "<!-- Release run 123 at $RELEASE_TEST_SHA -->" ;;
    *workflows/release.yml/dispatches*)
        [[ "$*" == *'X-GitHub-Api-Version: 2026-03-10'* ]]
        [[ "$*" == *"inputs[expected_sha]=$RELEASE_TEST_SHA"* ]]
        echo dispatch >> "$RELEASE_TEST_LOG"
        if [[ "$RELEASE_TEST_CASE" == no-id ]]; then echo '{}'; else echo '{"workflow_run_id":123}'; fi
        ;;
    'run rerun 123 --repo github.com/epazote/epazote --failed')
        echo retry >> "$RELEASE_TEST_LOG"
        ;;
    'run watch 123 --repo github.com/epazote/epazote --exit-status')
        echo watch >> "$RELEASE_TEST_LOG"
        if [[ "$RELEASE_TEST_CASE" == delayed && "$(grep -cFx watch "$RELEASE_TEST_LOG")" == 1 ]]; then
            exit 1
        fi
        ;;
    *'/actions/runs/123 --silent') ;;
    *'/actions/runs/123 --jq '*)
        sha=$RELEASE_TEST_SHA
        branch=develop
        case "$RELEASE_TEST_CASE" in
            release-failed) state='1 completed failure' ;;
            retry-fails) state='2 completed failure' ;;
            retry)
                if [[ "$(grep -cF watch "$RELEASE_TEST_LOG")" == 1 ]]; then
                    state='1 completed failure'
                else
                    state='2 completed success'
                fi
                ;;
            delayed)
                if [[ "$(grep -cFx watch "$RELEASE_TEST_LOG")" == 1 ]]; then
                    echo '{"message":"Not Found"}'
                    exit 1
                fi
                state='1 completed success'
                ;;
            publisher) state='2 completed success' ;;
            wrong-run-sha) sha=0000000000000000000000000000000000000000; state='1 completed success' ;;
            wrong-run-branch) branch=sandbox; state='1 completed success' ;;
            *) state='1 completed success' ;;
        esac
        printf '%s %s %s\n' "$sha" "$branch" "$state"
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
    'ls-remote --tags origin')
        if [[ "$RELEASE_TEST_CASE" == published || "$RELEASE_TEST_CASE" == publisher ]]; then
            printf '%s\trefs/tags/5.3.1\n' "$RELEASE_TEST_SHA"
        fi
        ;;
    "push origin $RELEASE_TEST_SHA:refs/heads/main") echo push >> "$RELEASE_TEST_LOG" ;;
    *) echo "Unexpected git arguments: $*" >&2; exit 2 ;;
esac
SH
chmod +x "$fixture/gh" "$fixture/git"
printf '#!/bin/sh\nexit 0\n' > "$fixture/sleep"
chmod +x "$fixture/sleep"
export PATH="$fixture:$PATH"

for scenario in pass coverage; do
    RELEASE_TEST_CASE=$scenario bash .github/scripts/ci-ok-status.sh epazote/epazote "$RELEASE_TEST_SHA"
done
for scenario in failed unrelated wrong-sha; do
    export RELEASE_TEST_CASE=$scenario
    expect_failure bash .github/scripts/ci-ok-status.sh epazote/epazote "$RELEASE_TEST_SHA"
done

check_refusal() {
    : > "$RELEASE_TEST_LOG"
    local output
    if output=$(RELEASE_TEST_CASE=$1 bash .github/scripts/release-develop.sh 2>&1) ||
        [[ "$output" != *"$2"* || "$(cat "$RELEASE_TEST_LOG")" != "$3" ]]; then
        printf 'Unexpected release result for %s:\n%s\nCalls:\n' "$1" "$output" >&2
        cat "$RELEASE_TEST_LOG" >&2
        exit 1
    fi
}
check_refusal failed 'CI OK is failure' ''
check_refusal no-id 'dispatch returned no run ID' dispatch
check_refusal release-failed 'ended with failure' $'dispatch\nwatch'
check_refusal published 'no Release run for it succeeded' ''
check_refusal partial 'did not list every Release run' ''
check_refusal retry-fails 'ended with failure' $'retry\nwatch'
check_refusal final-gate 'CI OK is failure' $'dispatch\nwatch'
check_refusal wrong-run-sha 'is not for develop at' $'dispatch\nwatch'
check_refusal wrong-run-branch 'is not for develop at' $'dispatch\nwatch'
check_release() {
    : > "$RELEASE_TEST_LOG"
    RELEASE_TEST_CASE=$1 bash .github/scripts/release-develop.sh
    [[ "$(cat "$RELEASE_TEST_LOG")" == "$2" ]]
}
check_release pass $'dispatch\nwatch\npush'
check_release delayed $'dispatch\nwatch\nwatch\npush'
check_release succeeded push
check_release active $'watch\npush'
check_release retry $'retry\nwatch\nwatch\npush'
check_release publisher $'retry\nwatch\npush'
echo 'Release version, CI gate, dispatch, and recovery checks passed.'
