#!/usr/bin/bash
# Required greenboot check: we can still log in. sshd and Tailscale must be up,
# since the machine is remote and has no other way in. Waits for them, as the
# network and Tailscale come up late.
# TIMEOUT and INTERVAL (seconds) can be overridden for tests.
timeout=${TIMEOUT:-300}
interval=${INTERVAL:-5}

problem() {
  systemctl is-active --quiet sshd.service || { echo "sshd is not active"; return; }
  systemctl is-active --quiet tailscaled.service || { echo "tailscaled is not active"; return; }
  state=$(tailscale status --json 2>/dev/null | jq -r '.BackendState // "unknown"' 2>/dev/null)
  [ "$state" = Running ] || echo "Tailscale BackendState is '${state:-unknown}', not Running"
}

end=$((SECONDS + timeout))
while :; do
  msg=$(problem)
  if [ -z "$msg" ]; then echo "sshd and Tailscale are up"; exit 0; fi
  [ "$SECONDS" -ge "$end" ] && break
  sleep "$interval"
done
echo "FAILED after ${timeout}s: $msg" >&2
exit 1
