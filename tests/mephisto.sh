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
