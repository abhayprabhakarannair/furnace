# mephisto-only checks. Sourced by check-image.sh, which defines check().
# Read files directly: systemd isn't running inside a build container.

# bootc's own update service, which our weekly timer starts. If upstream ever
# changes what it runs, we want to know before machines do.
check "updates apply, rebooting only if the image changed" \
  grep -qx 'ExecStart=/usr/bin/bootc upgrade --apply --quiet' \
    /usr/lib/systemd/system/bootc-fetch-apply-updates.service
check "nothing overrides the update command" \
  test ! -e /usr/lib/systemd/system/bootc-fetch-apply-updates.service.d

for cmd in fastfetch git gh tmux rg chezmoi mise; do
  check "$cmd installed" command -v "$cmd"
done

# Its real output (Disk (/var) instead of "/ 100%") only shows on a booted
# machine, where /var is its own mount; here we can only check the file parses.
check "fastfetch config is valid" \
  bash -c '[ -z "$(fastfetch --pipe -l none 2>&1 >/dev/null)" ]'

# Linger: run the image's own tmpfiles rule the way boot does, then check its result.
check "abhay's services keep running after logout (linger)" \
  bash -c 'systemd-tmpfiles --create --prefix /var/lib/systemd/linger >/dev/null 2>&1; test -f /var/lib/systemd/linger/abhay'

check "no weekly install-count ping (rpm-ostree-countme masked)" \
  bash -c '[ "$(systemctl is-enabled rpm-ostree-countme.timer 2>/dev/null)" = masked ]'

# Signature policy: mephisto may only install images that main's workflow signed.
# tests/signing.sh proves the mechanism; these check what the image ships.
policy=/etc/containers/policy.json
furnace=ghcr.io/abhayprabhakarannair/furnace
check "policy.json parses"                 jq -e . "$policy"
check "policy requires our signature on $furnace" \
  jq -e --arg s "$furnace" '.transports.docker[$s] == [{type: "sigstoreSigned", keyPath: "/usr/share/furnace/cosign.pub", signedIdentity: {type: "matchRepository"}}]' "$policy"
check "the cosign public key is a valid key" \
  ssh-keygen -i -m PKCS8 -f /usr/share/furnace/cosign.pub
# `bootc switch --enforce-container-sigpolicy` refuses a policy whose top-level
# default is insecureAcceptAnything, even with our stricter entry. So the default is
# reject, and each transport accepts anything on its own ("" scope): the same
# behaviour for every other image.
check "top-level default is reject (bootc refuses insecureAcceptAnything)" \
  jq -e '.default == [{type: "reject"}]' "$policy"
# /etc/containers/policy.json replaces the distro's /usr/share one as a whole, so it
# must stay the distro's policy, rewritten as above, plus our entry. Undo the rewrite
# on both and compare. If AlmaLinux changes theirs, this fails.
check "every transport accepts anything by default (\"\" scope)" \
  jq -e '[.transports[][""]] | all(. == [{type: "insecureAcceptAnything"}])' "$policy"
undo='.default = [{type: "insecureAcceptAnything"}] | .transports |= (map_values(del(.[""])) | with_entries(select(.value != {})))'
check "policy is the distro's plus our entry" \
  bash -c "diff <(jq -S '$undo' /usr/share/containers/policy.json) <(jq -S --arg s $furnace 'del(.transports.docker[\$s]) | $undo' $policy)"
check "registries.d reads sigstore attachments for $furnace" \
  grep -qx '  ghcr.io/abhayprabhakarannair/furnace:' /etc/containers/registries.d/furnace.yaml
