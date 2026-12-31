#!/bin/sh
set -eu
test "$#" = 1
image=$1
helper=python@sha256:0f67aa500f18586fe4e9bb124c4431661e28e5254fddab76027fc8b8fc751b8a
suffix=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
prefix=hhf-openbao-test-$suffix
net=$prefix-net
app=$prefix-app
cfg=$prefix-cfg
data=$prefix-data
fixture=$prefix-fixture
cleanup() {
  status=$?
  trap - EXIT
  docker rm -f "$app" >/dev/null 2>&1 || true
  docker volume rm "$cfg" "$data" "$fixture" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
  if ! docker info >/dev/null 2>&1 ||
     docker container inspect "$app" >/dev/null 2>&1 ||
     docker volume inspect "$cfg" >/dev/null 2>&1 ||
     docker volume inspect "$data" >/dev/null 2>&1 ||
     docker volume inspect "$fixture" >/dev/null 2>&1 ||
     docker network inspect "$net" >/dev/null 2>&1; then
    echo 'Scoped OpenBao fixture cleanup not confirmed' >&2; status=1
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges "$image" version | grep -F '2.7.4'
if docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges "$image" >/dev/null 2>&1; then
  echo 'default startup accepted missing operator config' >&2; exit 1
fi
docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --entrypoint sh "$image" -ec 'test "$(id -u):$(id -g)" = 1000:1000; test -s /usr/share/licenses/openbao/openbao-MPL-2.0-LICENSE; test -s /usr/share/licenses/openbao/postgresql-scram-LICENSE; test -s /usr/share/licenses/openbao/homedir-LICENSE; test -s /usr/share/licenses/openbao/GO-LICENSE; test -s /usr/share/licenses/openbao/GO-PATENTS; test -s /usr/share/licenses/openbao/reedsolomon-MIT-post-v1.0.0.txt; test ! -e /bao/config/bao.hcl; sha256sum /usr/local/bin/bao'
docker network create --internal "$net" >/dev/null
for vol in "$cfg" "$data" "$fixture"; do docker volume create "$vol" >/dev/null; done
# Explicitly isolated synthetic-only HTTP config; never embedded in candidate and not a production example.
docker run --rm -i --network none --read-only --cap-drop ALL --security-opt no-new-privileges --entrypoint sh -v "$cfg:/bao/config" "$image" -ec 'umask 077; cat > /bao/config/bao.hcl' <<'HCL'
disable_mlock = true
ui = false
api_addr = "http://bao:8200"
storage "pebbledb" {
  path = "/bao/data"
}
listener "tcp" {
  address = "0.0.0.0:8200"
  tls_disable = true
}
HCL
# Initialize private fixture volume from the same UID1000-owned directory. It is never mounted in app.
docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --entrypoint sh -v "$fixture:/bao/config" "$image" -ec 'test -w /bao/config'
docker run -d --name "$app" --network "$net" --network-alias bao --read-only --cap-drop ALL --security-opt no-new-privileges --memory 384m --cpus 1 --tmpfs /tmp:rw,nosuid,nodev,noexec,mode=1777 -v "$cfg:/bao/config:ro" -v "$data:/bao/data" "$image" >/dev/null
# Test-only helper is a pinned official image, no installed dependencies, no host mount/access.
client() {
  docker run --rm -i --network "$net" --read-only --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --memory 128m -e PYTHONDONTWRITEBYTECODE=1 -v "$fixture:/fixture" "$helper" python - "$1" < tests/integration.py
}
client create
docker restart "$app" >/dev/null
client restart
docker restart "$app" >/dev/null
client deleted
test "$(docker inspect --format '{{.Config.User}} {{.HostConfig.ReadonlyRootfs}} {{json .HostConfig.CapDrop}}' "$app")" = '1000:1000 true ["ALL"]'
test "$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/bao/config"}}{{.RW}}{{end}}{{end}}' "$app")" = false
test -z "$(docker port "$app")"
test "$(docker network inspect --format '{{.Internal}}' "$net")" = true
printf '%s\n' 'PASS native nonroot isolated OpenBao initialization, sealed/incorrect-unseal refusal, synthetic KV persistence/update/delete, stale CAS refusal, read-only token authorization, token revocation persists, private internal network/no exposed host port and fail-closed cleanup.'
