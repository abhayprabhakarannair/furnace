# mephisto runbook

Oracle Cloud ARM VM, AlmaLinux 10 bootc. Image: `ghcr.io/abhayprabhakarannair/furnace/mephisto`.

## Updates

mephisto installs updates by itself every **Sunday at 3 AM IST**: it downloads the newest image and reboots into it, but only if something changed.

- Apply now: `sudo bootc upgrade --apply` (downloads if needed, then reboots)
- When's the next update run: `systemctl list-timers bootc-fetch-apply-updates.timer`
- See what's running or staged: `sudo bootc status`
- Undo the last update: `sudo bootc rollback`, then reboot
- Files edited in `/etc` on the machine stop following the image, without a warning. List them with `sudo ostree admin config-diff`; to take the image's version again, copy it from `/usr/etc`: `sudo cp -a --remove-destination /usr/etc/FILE /etc/FILE`.
  - Never copy these back, they are meant to differ: `shadow`, `gshadow`, `passwd`, `group`, `machine-id`.
  - Files made by tmpfiles `A` entries (e.g. the SSH host keys) have no copy in `/usr/etc`.
  - For a unit symlink (e.g. under `/etc/systemd/system`), run `systemctl enable` on the unit instead of copying.

## Signed updates

Images are signed in CI by a key only `main`'s publish job can use (details: pipeline.md). mephisto checks the signature only after two manual steps, done once. bootc checks against the policy of the system that is *running*, so the policy has to be on the machine before you turn the check on.

1. **Get the image that ships the policy** (the first signed image), unchecked as usual, and reboot into it:
   ```sh
   sudo bootc upgrade --apply
   jq '.transports.docker["ghcr.io/abhayprabhakarannair/furnace"]' /etc/containers/policy.json   # must print a sigstoreSigned entry
   ls /usr/share/furnace/cosign.pub /etc/containers/registries.d/furnace.yaml
   sudo ostree admin config-diff | grep containers      # nothing about policy.json or registries.d: the machine has no copy of its own
   ```
   If `jq` prints `null`, don't go on: the machine kept its own policy file, which wins over the image's.
2. **Turn the check on:**
   ```sh
   sudo bootc switch --enforce-container-sigpolicy ghcr.io/abhayprabhakarannair/furnace/mephisto:latest
   ```
   It downloads the image (if needed), checks it against `/etc/containers/policy.json` and stages it for the next boot. Reboot or wait for Sunday's update. Skipping step 1 would show `ostree-image-signed` in `bootc status` while checking against the distro's permissive policy.

- **Check it's on:** `sudo bootc status`. The image should show a transport of `ostree-image-signed:docker://ghcr.io/...`; `ostree-unverified-registry` means unchecked.
- **Back out:** `sudo bootc switch ghcr.io/abhayprabhakarannair/furnace/mephisto:latest` (without the flag: unchecked again). If an update is refused and you need the machine now, `sudo bootc rollback` goes back to the previous image.
- **Updates fail with a signature error:** the image on GHCR isn't signed with the key in the installed image. Look at the latest `publish` run. After a key rotation, see pipeline.md before dropping the old key.

## Rescue

Oracle console → Instance → Console connection (serial console on `ttyAMA0`, log in as abhay). If an update broke the machine, pick the previous entry in the boot menu there, or run `sudo bootc rollback`.

## Reinstalling fresh (in place)

Gives a clean `/etc` and an empty `/var` (homes, logs, Tailscale state), like a new install, without touching the Oracle console's disks. The old system stays on disk until you delete it. `bootc install reset` is still marked experimental; this is how mephisto was reinstalled on 2026-12-05.

1. **Oracle console:** add a *temporary* ingress rule to the subnet's security list: TCP 22, source = your public IP `/32`. (Tailscale gets logged out by the reset.)
2. **Prepare the fresh system** (nothing changes until reboot):
   ```sh
   sudo bootc install reset --experimental \
     --target-imgref ghcr.io/abhayprabhakarannair/furnace/mephisto:latest
   sudo ostree admin status      # the new one is (staged), named like state-2026-0
   ```
   Don't pass `--stateroot NAME`: bootc then fails with "No such stateroot". Let it pick the name.
3. **Set abhay's password in the new system** before rebooting. Its `/etc/shadow` comes from the public image, so it has none. Replace `STATEROOT` with the staged name:
   ```sh
   sudo -i
   unshare -m bash               # private view, so the remount doesn't affect the running system
   umask 077
   mount -o remount,rw /sysroot
   SHADOW=$(ls /sysroot/ostree/deploy/STATEROOT/deploy/*.0/etc/shadow)
   HASH=$(openssl passwd -6)     # type the password twice
   awk -F: -v OFS=: -v h="$HASH" '$1=="abhay" {$2=h} 1' "$SHADOW" > /tmp/shadow
   cat /tmp/shadow > "$SHADOW" && rm /tmp/shadow    # in place: keeps its SELinux label
   grep -q '^abhay:\$6\$' "$SHADOW" && echo "password set"
   exit; exit
   sudo reboot
   ```
4. **Tailscale admin console:** remove the old `mephisto` (offline now), or the new one joins as `mephisto-1`.
5. **Rejoin,** from the laptop over the public IP:
   ```sh
   ssh-keygen -R <public-ip>; ssh-keygen -R mephisto.tail6aa22b.ts.net   # new host keys
   ssh -i ~/.ssh/mephisto abhay@<public-ip>
   sudo tailscale up --operator=abhay         # open the printed link
   ```
6. **Oracle console:** delete the temporary TCP 22 rule.
7. **Delete the old system** once the new one works (index 0 is the running one; remove the rest):
   ```sh
   sudo ostree admin status
   sudo ostree admin undeploy 1              # repeat until only the new system is listed
   sudo unshare -m sh -c 'mount -o remount,rw /sysroot && rm -rf /sysroot/ostree/deploy/OLD_STATEROOT'
   ```
8. **Turn the signature check back on.** A fresh install starts unchecked
   (`bootc status` shows `ostree-unverified-registry`). The keys and the policy come
   with the image, so this one command is all it takes:
   ```sh
   sudo bootc switch --enforce-container-sigpolicy ghcr.io/abhayprabhakarannair/furnace/mephisto:latest
   ```

If mephisto is unreachable or not on bootc anymore, the last resort is a new boot volume from Oracle's AlmaLinux 10 image (what mephisto was first created from), then `bootc install to-existing-root --acknowledge-destructive --cleanup` from it, and steps 3 onwards with the path from `ostree admin status`. Oracle may not offer *Replace boot volume* on this instance.
