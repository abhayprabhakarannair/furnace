# mephisto-only checks. Sourced by check-image.sh, which defines check().
# Read files directly: systemd isn't running inside a build container.

# bootc's own update service, which our weekly timer starts. If upstream ever
# changes what it runs, we want to know before machines do.
check "updates apply, rebooting only if the image changed" \
  grep -qx 'ExecStart=/usr/bin/bootc upgrade --apply --quiet' \
    /usr/lib/systemd/system/bootc-fetch-apply-updates.service
check "nothing overrides the update command" \
  test ! -e /usr/lib/systemd/system/bootc-fetch-apply-updates.service.d

for cmd in fastfetch git gh tmux rg; do
  check "$cmd installed" command -v "$cmd"
done
