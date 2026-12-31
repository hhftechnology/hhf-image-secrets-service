#!/bin/sh
# Offline check of official public release data. No trusted host keyring changes.
set -eu
base=$(cd "${TMPDIR:-/tmp}" && pwd -P)
tmp=$(mktemp -d "$base/hhf-openbao-verify.XXXXXX")
tmp=$(cd "$tmp" && pwd -P)
case "$tmp" in "$base"/hhf-openbao-verify.*) ;; *) exit 1 ;; esac
cleanup() {
  status=$?
  trap - EXIT
  gpgconf --homedir "$tmp" --kill gpg-agent >/dev/null 2>&1 || true
  rm -rf -- "$tmp"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
sha256sum -c <<'SUMS'
1862a196422947124282e026ea4e09d6f7c5d383b628d90c17906936e6e5a8e0  docs/baseline/release-key.asc
981220722918d0631b63947fd51ed25bba66ac003a99cb6d76b4d5ef86d3c9ef  docs/baseline/checksums.txt
8a85212fd04babd50b79f2ee90452bd9324f6086d253afaab4e7f08190d543ce  docs/baseline/checksums.txt.gpgsig
SUMS
gpg --no-options --homedir "$tmp" --batch --no-auto-key-retrieve --import docs/baseline/release-key.asc
gpg --no-options --homedir "$tmp" --batch --no-auto-key-retrieve --status-fd 1 --verify docs/baseline/checksums.txt.gpgsig docs/baseline/checksums.txt > "$tmp/status"
awk '$1=="[GNUPG:]" && $2=="VALIDSIG" && $3=="E617DCD4065C2AFC0B2CF7A7BA8BC08C0F691F94" && $NF=="66D15FDD87287219C8E15478D200CD702853E6D0"{ok=1} END{exit !ok}' "$tmp/status"
amd=07da74902ea02b35acf06dd5e446e02fd8dd982f82ca06a0ae6c4e27a38d0cd4
arm=983ce6e4c9bc431d2f8767f72286bb4989859c3526ecc30c529d2c36a7c098b8
grep -Fx "$amd  openbao_2.7.4_linux_amd64.tar.gz" docs/baseline/checksums.txt
grep -Fx "$arm  openbao_2.7.4_linux_arm64.tar.gz" docs/baseline/checksums.txt
grep -Fx "ADD --checksum=sha256:$amd https://github.com/openbao/openbao/releases/download/v2.7.4/openbao_2.7.4_linux_amd64.tar.gz /tmp/release.tar.gz" Dockerfile
grep -Fx "ADD --checksum=sha256:$arm https://github.com/openbao/openbao/releases/download/v2.7.4/openbao_2.7.4_linux_arm64.tar.gz /tmp/release.tar.gz" Dockerfile
printf '%s\n' 'PASS official signed checksums match both Dockerfile artifact pins and published signing fingerprint.'
