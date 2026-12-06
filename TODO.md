# furnace: to do

From a review of both repos on 2026-12-06 (four reviewers: dev container, furnace,
security, day-to-day use). Not started: these need a design review first.
Security hardening is tracked separately, not in this public repo.

## 1. Fix the publish gate

**Bugs** (`.github/workflows/build.yml`):
- **A revert publishes nothing.** The gate only asks whether `fp-<fingerprint>`
  exists, and GHCR keeps 10 of those. Publish A, then a broken B, then revert to A:
  A's tag is found, nothing is published, and `latest` stays on B. Fix: treat a build
  as unchanged only when `fp-<fp>` and `latest` have the same digest
  (`skopeo inspect --no-creds --format '{{.Digest}}'`).
- **Push order.** `fp-` is pushed before `latest`. If the `latest` push fails, every
  later run skips. Push the SHA tag, then `latest`, then `fp-` last, as the "done"
  marker.

**Risks:**
- The fingerprint (`rpm -qa` plus the trees of `common/` and `hosts/mephisto/`)
  misses a re-spun base image with the same packages. Add the base image digest.
- `skopeo inspect ... 2>&1` treats any error as "not published", so a rate limit
  means a duplicate publish and a needless reboot. Match "manifest unknown" only.

**Nits:**
- `persist-credentials: false` on both checkouts.
- Pass the token to `podman login` through `env:`.
- Add your own `org.opencontainers.image.revision` and `version` labels (the base's
  `almalinux-bootc` labels show today).
- Consider committing the Tailscale and mise `.repo` files instead of curling them,
  so they're in git and in the fingerprint.

## 2. Test more, and download less

**Missing tests** (`tests/mephisto.sh`): what the dev container and the machine
depend on:
- podman is installed;
- `/usr/lib/systemd/user/podman-restart.service` exists;
- the update timer's `OnCalendar` (`systemd-analyze calendar 'Sun 03:00
  Asia/Kolkata'`);
- `/etc/hostname`;
- the kargs file.

Bigger: a boot smoke test. Run `podman run -d --systemd=always <img> /sbin/init`,
then check that `systemctl is-system-running --wait` succeeds, that `sshd` and
`tailscaled` are active, and that `user@1000.service` is running (proves linger). A
real VM boot would also cover kargs: check whether GitHub's arm runners allow
nested KVM.

**Updates are 401 MB every time.** All installs are one layer, and `/usr/bin/mise`
alone is 167 MB and changes almost daily, so nearly every Sunday is a full download
and a reboot. Options:
- rechunk the image so updates fetch only changed packages
  (`rpm-ostree compose build-chunked-oci` / `bootc-base-imagectl rechunk`);
- or drop mise from the host if it only serves Node and the devcontainer CLI.

**Other:**
- `/etc` files edited on the machine (sshd config, subuid/subgid, hostname) stop
  following the image without any warning. CI tests the image, not the machine.
  Add a runbook step or a weekly check: `sudo ostree admin config-diff`.
- A slow update can still be rebooting at 03:30, when the dev container rebuild
  starts. Coordinate with dotfiles: skip the rebuild while bootc is busy.
- Notify on failure: an `OnFailure=` drop-in for `bootc-fetch-apply-updates.service`,
  shared with the dotfiles notification service.
- The host runs in UTC (the timers name Asia/Kolkata, so their order is right).
  Optional: `/etc/localtime` pointing to Asia/Kolkata in the image, for logs and
  `date`.
- The update timer has no `Persistent=`, so a machine that's down at 03:00 skips a
  week. Decide whether that's intended.
- `keepalive` (`PUT .../enable`) resetting the 60-day timer is undocumented
  behaviour: verify or replace it.

## 3. Skip the build when only docs change

Every PR builds and tests the full image, even when it changes only docs (furnace#14,
docs only, took 14 minutes). A workflow-level `paths:` filter won't do: a required
check that never runs leaves the PR waiting forever. Instead, add a first step to the
job that diffs the PR against its base. When only `*.md`, `docs/` or `TODO.md`
changed, skip the build and test steps, so the job still passes quickly. On `main`,
`schedule` and `workflow_dispatch`, always run in full.
