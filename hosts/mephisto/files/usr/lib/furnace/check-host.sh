# mephisto-only checks. Sourced by tests/check-image.sh, which defines check().
# Read files directly: systemd isn't running inside a build container.

timer_dropin=/usr/lib/systemd/system/bootc-fetch-apply-updates.timer.d/weekly.conf
check "updates run Sunday 3 AM IST" \
  grep -qx 'OnCalendar=Sun 03:00 Asia/Kolkata' "$timer_dropin"
check "bootc's default 8-hour schedule is turned off" \
  grep -qx 'OnUnitInactiveSec=' "$timer_dropin"
check "updates apply (and reboot only if changed)" \
  grep -qx 'ExecStart=/usr/bin/bootc upgrade --apply --quiet' /usr/lib/systemd/system/bootc-fetch-apply-updates.service
check "nothing overrides the update command" \
  test ! -e /usr/lib/systemd/system/bootc-fetch-apply-updates.service.d
check "serial console on Oracle ARM" \
  grep -q 'console=ttyAMA0' /usr/lib/bootc/kargs.d/10-oracle-console.toml
check "hostname is mephisto" \
  grep -qx mephisto /etc/hostname
check "fastfetch installed" command -v fastfetch
