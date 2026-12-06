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
  # NeedsLogin means the Tailscale login expired. That is not the image's fault and
  # a rollback can't fix it (the login lives in /var), so it must not fail the boot.
  case $state in
    Running) ;;
    NeedsLogin) echo "WARNING: Tailscale needs a new login: run 'sudo tailscale up --operator=abhay'" ;;
    *) echo "Tailscale BackendState is '${state:-unknown}', not Running" ;;
  esac
}

end=$((SECONDS + timeout))
while :; do
  msg=$(problem)
  case $msg in
    "") echo "sshd and Tailscale are up"; exit 0 ;;
    WARNING:*) echo "$msg"; exit 0 ;;
  esac
  [ "$SECONDS" -ge "$end" ] && break
  sleep "$interval"
done
echo "FAILED after ${timeout}s: $msg" >&2
exit 1
