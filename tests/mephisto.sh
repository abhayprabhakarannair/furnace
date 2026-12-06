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

# greenboot: retry a bad update 3 times, then roll back. Needs GRUB to count boots
# down, which greenboot-grub-sync arranges (the first checks below).
check "greenboot installed" rpm -q greenboot
check "greenboot-default-health-checks NOT installed (its checks don't fit here)" \
  bash -c '! rpm -q greenboot-default-health-checks'
for unit in greenboot-healthcheck.service greenboot-set-rollback-trigger.service greenboot-grub-sync.service; do
  check "$unit enabled" bash -c "[ \"\$(systemctl is-enabled $unit)\" = enabled ]"
done
dropin=/usr/lib/systemd/system/greenboot-healthcheck.service.d/furnace.conf
check "greenboot-healthcheck drop-in present" test -f "$dropin"
snippet=/usr/lib/bootupd/grub2-static/configs.d/08_greenboot.cfg
check "greenboot's GRUB snippet decrements boot_counter (the guard greps for it)" \
  grep -q 'decrement boot_counter' "$snippet"
check "kargs: panic=10" grep -q '"panic=10"' /usr/lib/bootc/kargs.d/20-panic.toml

# The required check, against stub systemctl/tailscale.
t=$(mktemp -d)
mkdir "$t/bin"
cat >"$t/bin/systemctl" <<'EOS'
#!/bin/sh
[ "$3" = "$DOWN" ] && exit 3; exit 0
EOS
cat >"$t/bin/tailscale" <<'EOS'
#!/bin/sh
echo "{\"BackendState\": \"$TS_STATE\"}"
EOS
chmod +x "$t/bin/"*
gb=/usr/lib/greenboot/check/required.d/10-ssh-tailscale.sh
gbrun() { env PATH="$t/bin:$PATH" TIMEOUT=1 INTERVAL=1 "$@" "$gb"; }
check "check: passes when sshd and Tailscale are up" gbrun TS_STATE=Running DOWN=none
gbfail() { ! gbrun "$@"; }
check "check: fails when sshd is down" gbfail TS_STATE=Running DOWN=sshd.service
check "check: fails when Tailscale needs machine auth" gbfail TS_STATE=NeedsMachineAuth DOWN=none
check "check: fails when Tailscale is stopped" gbfail TS_STATE=Stopped DOWN=none
# An expired Tailscale login isn't the image's fault; a rollback can't fix it.
check "check: NeedsLogin passes" gbrun TS_STATE=NeedsLogin DOWN=none
gbwarn() { gbrun TS_STATE=NeedsLogin DOWN=none 2>/dev/null | grep -q 'sudo tailscale up --operator=abhay'; }
check "check: NeedsLogin warns on stdout to re-login" gbwarn

# The snippet sync, against fixture directories.
sync=/usr/libexec/furnace/greenboot-grub-sync
hdr='# Managed by furnace (greenboot-grub-sync): copy of 08_greenboot.cfg. Do not edit.'
marker41="### BEGIN 41_custom.cfg ###"
fx() { rm -rf "$t/g"; mkdir -p "$t/g"; echo "$1" >"$t/g/grub.cfg"; }
runsync() { GRUB_DIR="$t/g" SNIPPET="$snippet" "$sync"; }
want() { { echo "$hdr"; cat "$snippet"; } | cmp -s - "$t/g/custom.cfg"; }
fx "$marker41"
runsync
check "sync: missing custom.cfg is created (header + snippet, mode 0600)" \
  bash -c "[ \"\$(stat -c %a $t/g/custom.cfg)\" = 600 ]"
check "sync: created content is header + snippet" want
touch -d @978307200 "$t/g/custom.cfg"
runsync
check "sync: identical custom.cfg is left untouched" \
  bash -c "[ \"\$(stat -c %Y $t/g/custom.cfg)\" = 978307200 ]"
echo stale | { echo "$hdr"; cat; } >"$t/g/custom.cfg"
runsync
check "sync: stale copy of ours is updated" want
fx '### BEGIN 08_greenboot.cfg ###'
{ echo "$hdr"; echo old; } >"$t/g/custom.cfg"
runsync
check "sync: grub.cfg already has the snippet, so our custom.cfg is removed" test ! -e "$t/g/custom.cfg"
fx "$marker41"
echo "someone else's" >"$t/g/custom.cfg"
check "sync: foreign custom.cfg makes it fail" bash -c "! GRUB_DIR=$t/g SNIPPET=$snippet $sync 2>/dev/null"
check "sync: foreign custom.cfg is left untouched" bash -c "[ \"\$(cat $t/g/custom.cfg)\" = \"someone else's\" ]"
# grub.cfg counts on its own: a foreign custom.cfg is no problem, only a warning.
fx '### BEGIN 08_greenboot.cfg ###'
echo "someone else's" >"$t/g/custom.cfg"
check "sync: snippet in grub.cfg + foreign custom.cfg: warns, exits 0" \
  bash -c "GRUB_DIR=$t/g SNIPPET=$snippet $sync 2>/dev/null"
check "sync: ...and leaves it untouched" bash -c "[ \"\$(cat $t/g/custom.cfg)\" = \"someone else's\" ]"
# custom.cfg only counts if grub.cfg sources it.
fx "# static"
check "sync: grub.cfg neither counts nor sources custom.cfg: fails" bash -c "! GRUB_DIR=$t/g SNIPPET=$snippet $sync 2>/dev/null"
check "sync: ...and writes nothing" test -z "$(ls -A $t/g | grep -v '^grub.cfg$')"
fx "$marker41"
check "sync: missing snippet file fails" bash -c "! GRUB_DIR=$t/g SNIPPET=$t/nope $sync 2>/dev/null"
check "sync: ...and writes nothing (no header-only file)" test -z "$(ls -A $t/g | grep -v '^grub.cfg$')"

# The guard's own command, taken from the drop-in, run against fixture files.
guard=$(sed -n 's/^ExecCondition=//p' "$dropin")
g() { # g <grub.cfg content> <custom.cfg content>: run the guard on those files
  printf '%s\n' "$1" >"$t/grub.cfg"; printf '%s\n' "$2" >"$t/custom.cfg"
  bash -c "${guard//\/boot\/grub2\//$t/}"
}
gno() { ! g "$@"; }
check "guard: snippet in grub.cfg passes"   g "decrement boot_counter" "x"
check "guard: snippet in custom.cfg, sourced by grub.cfg, passes" g "$marker41" "decrement boot_counter"
check "guard: snippet in custom.cfg but grub.cfg doesn't source it fails" gno "x" "decrement boot_counter"
# A fresh install: the snippet is in grub.cfg and there is no custom.cfg. grep -s
# must stay quiet about the missing file and still return 0.
check "guard: snippet in grub.cfg, custom.cfg absent, passes" \
  bash -c "printf 'decrement boot_counter\n' >$t/grub.cfg; rm -f $t/custom.cfg; ${guard//\/boot\/grub2\//$t/}"
check "guard: no snippet fails"             gno x x

# greenboot itself finds our script. In a container it can't see systemd, so the
# script fails (sshd "not active"); we only check that it was run.
check "greenboot runs our required check" \
  bash -c "TIMEOUT=1 INTERVAL=1 /usr/libexec/greenboot/greenboot health-check 2>&1 | grep -q 'running required check $gb'"
