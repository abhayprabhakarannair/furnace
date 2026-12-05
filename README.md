# furnace

My machines' operating systems as [bootc](https://bootc-dev.github.io/bootc/) images.
Each host's OS is a `Containerfile`. GitHub Actions builds it and pushes it to GHCR,
and the machine updates itself from there.

```
common/            files shared by every host (user abhay, SSH keys and rules)
hosts/<name>/      Containerfile + host-only files (update schedule, console)
tests/             checks run on every image: check-image.sh + <host>.sh
```

| Host | Image | Base |
|---|---|---|
| mephisto (Oracle Cloud, ARM) | `ghcr.io/abhayprabhakarannair/furnace/mephisto` | AlmaLinux 10 bootc |

**Who can log in:** abhay only, with a key from `common/usr/share/ssh/authorized_keys/abhay`: the laptop's and the phone's (Herdr app), each labelled. SSH is reachable only over Tailscale. Lost a device? Remove it from Tailscale first (cuts it off at once), then delete its key line in a PR.

**No secrets in this repo, and none in the images.** Both are public. Passwords, logins and tokens are set on the machine and live in `/etc` or `/var`, which persist across image updates. The SSH key in the image is a *public* key, so that's fine.

## Changing a machine

1. Edit `hosts/<name>/Containerfile` (or files under `common/` or `hosts/<name>/files/`) on a branch, and open a pull request. `main` is protected: changes land only through a PR whose checks passed.
2. After merge, Actions builds the image, checks it, and publishes `:latest` only if every check passed **and** the OS actually changed. It also rebuilds daily to pick up AlmaLinux updates; days with no package changes publish nothing.
3. mephisto installs updates by itself every **Sunday at 3 AM IST**: it downloads the newest image and reboots into it, but only if something changed.
   - Apply now: `sudo bootc upgrade --apply` (downloads if needed, then reboots)
   - When's the next update run: `systemctl list-timers bootc-fetch-apply-updates.timer`
   - See what's running or staged: `sudo bootc status`
   - Undo the last update: `sudo bootc rollback`, then reboot

`/usr` is read-only and comes from the image. Packages are added in the Containerfile, not with `dnf install` on the machine.

## Checks before publishing

Nothing reaches a machine unless it passes, in this order:

1. **gitleaks** scans the repo's whole history for secrets (tokens, private keys, passwords). This repo is public: a leaked secret is readable by anyone.
2. **`bootc container lint --fatal-warnings`** (last line of each Containerfile): bootc's own image checks; any warning fails the build.
3. **`tests/check-image.sh <host>`**, run inside the built image: login rules (only abhay, key only, no root), services enabled on boot, valid unit files, tools. Then **`tests/<host>.sh`**: that machine's own checks. A host without one fails.

Run them locally before pushing:

```sh
podman build -f hosts/mephisto/Containerfile -t localhost/furnace-mephisto:test .
podman run --rm -v ./tests:/tests:ro,Z localhost/furnace-mephisto:test /tests/check-image.sh mephisto
```

Pull requests run the same build and checks, but never publish.

## Publishing and housekeeping

- Each published image gets three tags: `latest`, the commit SHA, and `fp-<fingerprint>` (a hash of every installed package version plus this host's files). A build whose fingerprint is already published is skipped, so machines don't download or reboot for nothing.
- GHCR keeps the 10 newest versions; older ones are deleted after each publish.
- Every action and the gitleaks image are pinned to an exact commit or digest. Dependabot opens a PR when an action has a new release; the gitleaks digest (`GITLEAKS` in the workflow) is updated by hand.

## Adding a login user later

bootc keeps a machine's own copy of any `/etc` file changed there. `/etc/shadow` changes as soon as you set a password, so a login user added by a later image gets no shadow line, and its logins fail ("could not obtain user info"). Fix it once on the machine:

```sh
sudo sh -c 'echo "NAME:!*:::::::" >> /etc/shadow; echo "NAME:!::" >> /etc/gshadow'
```

Service users (for containers etc.) don't log in, so they don't need this.

## Reinstalling mephisto fresh (in place)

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

If mephisto is unreachable or not on bootc anymore, the last resort is a new boot volume from Oracle's AlmaLinux 10 image (what mephisto was first created from), then `bootc install to-existing-root --acknowledge-destructive --cleanup` from it, and steps 3 onwards with the path from `ostree admin status`. Oracle may not offer *Replace boot volume* on this instance.

Rescue: Oracle console → Instance → Console connection (serial console on `ttyAMA0`, log in as abhay). If an update broke the machine, pick the previous entry in the boot menu there, or run `sudo bootc rollback`.
