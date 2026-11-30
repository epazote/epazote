#!/usr/bin/env bash
set -euo pipefail

image=${1:?Expected an image tag}
version=${2:?Expected a release version}
engine=${CONTAINER_ENGINE:-docker}
options=(--read-only --network=none --cap-drop=ALL --security-opt=no-new-privileges)
user="$("$engine" image inspect --format '{{.Config.User}}' "$image")"
[[ "$user" == 65532:65532 ]] || { echo "Unexpected image user: $user" >&2; exit 1; }
actual="$("$engine" run --rm "${options[@]}" "$image" -V)"
[[ "$actual" == "epazote $version" ]] || { echo "Unexpected image version: $actual" >&2; exit 1; }

dir="$(mktemp -d)"
container=
trap '
    if [[ -n "$container" ]]; then
        "$engine" rm -f "$container" >/dev/null
    fi
    rm -rf -- "$dir"
' EXIT
cat > "$dir/epazote.yml" <<'YAML'
services:
  container:
    test: |
      test "$(id -u)" = 65532 && test -s /etc/ssl/certs/ca-certificates.crt &&
        sh -c 'sleep 0.05 &'
    every: 1s
    expect:
      status: 0
YAML
chmod 0644 "$dir/epazote.yml"
volume_options=ro
if [[ "$engine" == podman ]]; then volume_options=ro,Z; fi
container="$("$engine" run --detach "${options[@]}" \
    --volume "$dir/epazote.yml:/etc/epazote/epazote.yml:$volume_options" "$image")"
for _ in {1..30}; do
    if metrics="$("$engine" exec "$container" wget -qO - http://127.0.0.1:9080/metrics 2>/dev/null)" &&
        grep -Fxq 'epazote_status{service_name="container"} 1' <<<"$metrics"; then
        for _ in {1..10}; do
            processes="$("$engine" exec "$container" ps -o stat)"
            if ! grep -q '^Z' <<<"$processes"; then
                "$engine" stop -t 5 "$container" >/dev/null
                [[ "$("$engine" inspect --format '{{.State.ExitCode}}' "$container")" == 0 ]]
                echo "$actual served metrics, reaped a background process, and passed the shell and CA bundle check as $user."
                exit 0
            fi
            sleep 0.1
        done
        echo "The image left an orphaned process unreaped." >&2
        exit 1
    fi
    sleep 1
done
"$engine" logs "$container" >&2
echo "The image did not report a healthy command check." >&2
exit 1
