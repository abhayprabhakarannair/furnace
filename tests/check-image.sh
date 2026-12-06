#!/usr/bin/bash
# Checks run inside a built image, before it is published.
# Usage (from the repo root):
#   podman run --rm -v ./tests:/tests:ro,Z <image> /tests/check-image.sh <host>
# Runs the shared checks below, then tests/<host>.sh.
# Each check prints PASS or FAIL; the script exits non-zero if any check failed.
set -uo pipefail

host=${1:?usage: check-image.sh <host>}
failed=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; failed=1; }
check() { # check "description" command...
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then pass "$what"; else fail "$what"; fi
}

echo "== login: only abhay, key only, no root"
check "user abhay exists"              getent passwd abhay
check "abhay is in wheel (sudo)"       bash -c 'id -nG abhay | grep -qw wheel'
key=/usr/share/ssh/authorized_keys/abhay
check "abhay's SSH key is in the image" test -s "$key"
check "SSH key file is root-owned, not writable by others" \
  bash -c "[ \"\$(stat -c %U:%a $key)\" = root:644 ]"
check "every SSH key line is a valid public key" \
  bash -c "grep -v '^#' $key | grep . | while read -r line; do echo \"\$line\" | ssh-keygen -lf - || exit 1; done"

# sshd refuses to start without host keys; make throwaway ones for the test.
ssh-keygen -A >/dev/null 2>&1
check "sshd config is valid"           sshd -t
sshd_is() { sshd -T 2>/dev/null | grep -qix "$1"; }
check "sshd: only abhay may log in" \
  bash -c '[ "$(sshd -T 2>/dev/null | grep -i "^allowusers ")" = "allowusers abhay" ]'
check "sshd: root login refused"       sshd_is "permitrootlogin no"
check "sshd: passwords refused"        sshd_is "passwordauthentication no"
check "sshd: keys only"                sshd_is "authenticationmethods publickey"
check "sshd: no agent forwarding"      sshd_is "allowagentforwarding no"

# Rootless podman maps container users onto these ranges. useradd fills them
# in; systemd-sysusers (which creates abhay) doesn't, so the image ships them.
# 1048576 (not the usual 65536) so a rootless container can run its own rootless
# podman with a full 65536 range: the dev container's nested containers need it.
check "abhay has subordinate UIDs (rootless podman)" bash -c '[ "$(getsubids abhay)" = "0: abhay 524288 1048576" ]'
check "abhay has subordinate GIDs (rootless podman)" bash -c '[ "$(getsubids -g abhay)" = "0: abhay 524288 1048576" ]'

echo "== services start on boot"
for unit in sshd.service NetworkManager.service chronyd.service \
            tailscaled.service bootc-fetch-apply-updates.timer; do
  check "$unit enabled" bash -c "[ \"\$(systemctl is-enabled $unit)\" = enabled ]"
done

echo "== unit files are valid"
for unit in tailscaled.service bootc-fetch-apply-updates.timer bootc-fetch-apply-updates.service; do
  # systemd-analyze prints warnings without failing, so treat any output as a failure.
  check "$unit" bash -c "[ -z \"\$(systemd-analyze verify $unit 2>&1)\" ]"
done

echo "== tools"
for cmd in bootc tailscale tailscaled; do
  check "$cmd installed" command -v "$cmd"
done

echo "== host: $host"
if [ -f "/tests/$host.sh" ]; then
  source "/tests/$host.sh"
else
  fail "tests/$host.sh exists"
fi

echo
if [ "$failed" -ne 0 ]; then echo "Some checks FAILED."; exit 1; fi
echo "All checks passed."
