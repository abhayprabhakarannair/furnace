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
check "fastfetch installed" command -v fastfetch

# The agent account: a normal user for coding agents, never an admin.
check "user agent exists"                 getent passwd agent
check "agent is NOT in wheel (no sudo)"   bash -c '! id -nG agent | grep -qw wheel'
check "agent has a sysusers entry"        grep -q '^u agent ' /usr/lib/sysusers.d/agent.conf
check "agent's home is private (0700)"    grep -qx 'd /var/home/agent 0700 agent agent -' /usr/lib/tmpfiles.d/agent.conf
check "agent's services keep running after logout (linger)" \
  grep -q '^f /var/lib/systemd/linger/agent ' /usr/lib/tmpfiles.d/agent.conf
check "agent's SSH key is a valid public key" ssh-keygen -lf /usr/share/ssh/authorized_keys/agent
check "sshd: exactly abhay and agent may log in" \
  bash -c '[ "$(sshd -T 2>/dev/null | grep -i "^allowusers " | awk "{print \$2}" | sort -u | paste -sd,)" = "abhay,agent" ]'

# Tools the agents use.
for cmd in git gh tmux rg; do
  check "$cmd installed" command -v "$cmd"
done
