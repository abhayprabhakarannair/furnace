#!/usr/bin/bash
# Proves the signature policy works, with the skopeo INSIDE the image (the same
# containers/image code bootc uses). Needs podman, cosign and jq on the runner.
# Usage (from the repo root): tests/signing.sh <image>
#
# A local registry stands in for GHCR. Two tiny images go in: one signed with a
# throwaway key, one unsigned. The image's own policy.json and registries.d are
# copied with the furnace entry moved to the local registry's name, so what is
# tested is the shipped policy, not a lookalike. Expected:
#   - throwaway key as the trusted key: signed image accepted, unsigned rejected;
#   - the shipped cosign.pub as the trusted key: the signed image is rejected
#     (made by a key that isn't ours), and an unsigned image outside the furnace
#     scope is still accepted (the policy only tightens our own images).
set -euo pipefail

image=${1:?usage: signing.sh <image>}
# Pinned by digest, like every image CI pulls.
registry=docker.io/library/registry:2@sha256:a3d8aaa63ed8681a604f1dea0aa03f100d5895b6a58ace528858a7b332415373
scope=ghcr.io/abhayprabhakarannair/furnace

work=$(mktemp -d)
name=furnace-signing-registry-$$
cleanup() { podman rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$work"; }
trap cleanup EXIT

failed=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; failed=1; }

# Retried: Docker Hub rate limits. (No `podman pull --retry` on the runner's older podman.)
for i in 1 2 3; do podman pull -q "$registry" >/dev/null && break; [ "$i" -lt 3 ] && sleep 10; done
podman run -d --name "$name" -p 127.0.0.1::5000 "$registry" >/dev/null
port=$(podman port "$name" 5000/tcp | sed 's/.*://;q')
repo=localhost:$port/furnace-test
for _ in $(seq 30); do curl -fs "http://localhost:$port/v2/" >/dev/null && break; sleep 1; done
curl -fs "http://localhost:$port/v2/" >/dev/null || { echo "FAIL  registry did not start"; exit 1; }

# Two different tiny images: signed and unsigned.
for n in signed unsigned; do
  mkdir "$work/$n"; echo "$n" > "$work/$n/hello"
  printf 'FROM scratch\nCOPY hello /hello\n' > "$work/$n/Containerfile"
  podman build -q -t "localhost/furnace-test-$n" "$work/$n" >/dev/null
  podman push -q --tls-verify=false --digestfile "$work/$n.digest" "localhost/furnace-test-$n" "docker://$repo/$n:t" >/dev/null
done
# The unsigned image again, outside the furnace scope: everything else must still pull.
podman push -q --tls-verify=false "localhost/furnace-test-unsigned" "docker://localhost:$port/other/unsigned:t" >/dev/null
other=localhost:$port/other/unsigned:t
signed=$repo/signed@$(cat "$work/signed.digest")
unsigned=$repo/unsigned@$(cat "$work/unsigned.digest")

# Throwaway key; sign the digest (the old sigstore attachment format that
# containers/image reads; no transparency log).
(cd "$work" && COSIGN_PASSWORD= cosign generate-key-pair >/dev/null)
COSIGN_PASSWORD= cosign sign --yes --key "$work/cosign.key" --tlog-upload=false \
  --allow-insecure-registry "$signed" >/dev/null 2>&1

# The image's own config, with the furnace scope renamed to the local registry.
podman run --rm "$image" cat /etc/containers/policy.json > "$work/shipped-policy.json"
podman run --rm "$image" cat /etc/containers/registries.d/furnace.yaml \
  | sed "s#$scope#$repo#" > "$work/registries.yaml"
mkdir "$work/registries.d"; mv "$work/registries.yaml" "$work/registries.d/furnace.yaml"
jq --arg from "$scope" --arg to "$repo" \
  '.transports.docker[$to] = .transports.docker[$from]' "$work/shipped-policy.json" > "$work/policy-shipped-key.json"
jq --arg to "$repo" '.transports.docker[$to][0].keyPath = "/work/cosign.pub"' \
  "$work/policy-shipped-key.json" > "$work/policy-test-key.json"

# copies <policy file> <image ref>: skopeo from the image copies it, under that policy.
copies() {
  podman run --rm --network host -v "$work:/work:ro,Z" "$image" \
    skopeo --policy "/work/$1" --registries.d /work/registries.d \
    copy --src-tls-verify=false "docker://$2" dir:/tmp/out >"$work/last.log" 2>&1
}
check_ok()  { if copies "$2" "$3"; then pass "$1"; else fail "$1"; sed 's/^/      /' "$work/last.log"; fi; }
# A rejection only counts if it is the policy talking, not a network or config error.
check_no()  { if copies "$2" "$3"; then fail "$1"; elif grep -q "Source image rejected" "$work/last.log"; then pass "$1"; sed "s/^/      /" "$work/last.log" | tail -2; else fail "$1 (failed for another reason)"; sed "s/^/      /" "$work/last.log"; fi; }

check_ok "signed image accepted when its key is trusted"       policy-test-key.json    "$signed"
check_no "unsigned image rejected"                             policy-test-key.json    "$unsigned"
check_no "image signed by another key rejected (shipped key)"  policy-shipped-key.json "$signed"
check_ok "unsigned image outside our scope accepted (shipped)" policy-shipped-key.json "$other"

[ "$failed" -eq 0 ] && echo "Signing checks passed." || { echo "Signing checks FAILED."; exit 1; }
