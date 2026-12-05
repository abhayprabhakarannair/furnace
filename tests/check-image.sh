#!/usr/bin/bash
# Checks run inside a built image, before it is published.
# Usage (from the repo root):
#   podman run --rm -v ./tests:/tests:ro,Z <image> /tests/check-image.sh
# Each check prints PASS or FAIL; the script exits non-zero if any check failed.
set -uo pipefail

failed=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; failed=1; }
check() { # check "description" command...
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then pass "$what"; else fail "$what"; fi
}

echo "== image"
check "bootc lint passes with no warnings" bootc container lint --fatal-warnings

echo "== login: user abhay, key only, no root"
check "user abhay exists"              getent passwd abhay
check "abhay is in wheel (sudo)"       bash -c 'id -nG abhay | grep -qw wheel'
check "abhay has a sysusers entry"     grep -q '^u abhay ' /usr/lib/sysusers.d/abhay.conf
key=/usr/share/ssh/authorized_keys/abhay
check "abhay's SSH key is in the image" test -s "$key"
check "SSH key file is root-owned, not writable by others" \
  bash -c "[ \"\$(stat -c %U:%a $key)\" = root:644 ]"
check "SSH key is a valid public key"  ssh-keygen -lf "$key"

# sshd refuses to start without host keys; make throwaway ones for the test.
ssh-keygen -A >/dev/null 2>&1
check "sshd config is valid"           sshd -t
sshd_is() { sshd -T 2>/dev/null | grep -qix "$1"; }
check "sshd: abhay may log in"         sshd_is "allowusers abhay"
check "sshd: root is never an allowed user" \
  bash -c '! sshd -T 2>/dev/null | grep -qix "allowusers root"'
check "sshd: root login refused"       sshd_is "permitrootlogin no"
check "sshd: passwords refused"        sshd_is "passwordauthentication no"
check "sshd: keys only"                sshd_is "authenticationmethods publickey"
check "sshd: no agent forwarding"      sshd_is "allowagentforwarding no"

echo "== services start on boot"
for unit in sshd.service NetworkManager.service chronyd.service \
            tailscaled.service bootc-fetch-apply-updates.timer furnace-shadow-sync.service; do
  check "$unit enabled" bash -c "[ \"\$(systemctl is-enabled $unit)\" = enabled ]"
done

echo "== unit files are valid"
for unit in tailscaled.service bootc-fetch-apply-updates.timer bootc-fetch-apply-updates.service \
            furnace-shadow-sync.service; do
  # systemd-analyze prints warnings without failing, so treat any output as a failure.
  check "$unit" bash -c "[ -z \"\$(systemd-analyze verify $unit 2>&1)\" ]"
done

echo "== users survive image updates"
# Recreate the bootc /etc-merge bug: a user in /etc/passwd with no /etc/shadow
# entry. shadow-sync must add a locked entry and leave other entries alone.
check "every user has a shadow entry" \
  bash -c '[ -z "$(awk -F: "NR==FNR{s[\$1]=1;next} !(\$1 in s){print \$1}" /etc/shadow /etc/passwd)" ]'
# Exactly what happened on mephisto: agent lost its shadow line, abhay kept a
# password. Afterwards agent must be locked and every other line unchanged.
check "shadow-sync repairs a missing user and touches nothing else" bash -c '
  set -e
  cp -a /etc/shadow /tmp/shadow.orig
  sed -i "/^abhay:/s/^abhay:[^:]*:/abhay:\$6\$testhash:/; /^agent:/d" /etc/shadow
  grep -v "^agent:" /etc/shadow > /tmp/others.before
  /usr/libexec/furnace/shadow-sync >/dev/null
  grep -v "^agent:" /etc/shadow > /tmp/others.after
  locked=$(passwd -S agent | cut -d" " -f2)
  cp -a /tmp/shadow.orig /etc/shadow
  [ "$locked" = L ] && cmp -s /tmp/others.before /tmp/others.after'
check "shadow-sync changes nothing when all users have entries" bash -c '
  sum=$(sha256sum < /etc/shadow); /usr/libexec/furnace/shadow-sync >/dev/null
  [ "$sum" = "$(sha256sum < /etc/shadow)" ]'

echo "== tools"
for cmd in bootc tailscale tailscaled; do
  check "$cmd installed" command -v "$cmd"
done

# Host-specific checks, if the image ships them.
if [ -x /usr/lib/furnace/check-host.sh ]; then
  echo "== host"
  source /usr/lib/furnace/check-host.sh
fi

echo
if [ "$failed" -ne 0 ]; then echo "Some checks FAILED."; exit 1; fi
echo "All checks passed."
