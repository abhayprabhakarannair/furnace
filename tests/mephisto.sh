# mephisto-only checks. Sourced by check-image.sh, which defines check().
# Read files directly: systemd isn't running inside a build container.

# bootc's own update service, which our weekly timer starts. If upstream ever
# changes what it runs, we want to know before machines do.
check "updates apply, rebooting only if the image changed" \
  grep -qx 'ExecStart=/usr/bin/bootc upgrade --apply --quiet' \
    /usr/lib/systemd/system/bootc-fetch-apply-updates.service
check "nothing overrides the update command" \
  test ! -e /usr/lib/systemd/system/bootc-fetch-apply-updates.service.d

for cmd in fastfetch git gh tmux rg chezmoi; do
  check "$cmd installed" command -v "$cmd"
done

# Its real output (Disk (/var) instead of "/ 100%") only shows on a booted
# machine, where /var is its own mount; here we can only check the file parses.
check "fastfetch config is valid" \
  bash -c '[ -z "$(fastfetch --pipe -l none 2>&1 >/dev/null)" ]'
