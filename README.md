# furnace

My machines' operating systems as [bootc](https://bootc-dev.github.io/bootc/) images.
Each host's OS is a `Containerfile`. GitHub Actions builds it and pushes it to GHCR,
and the machine updates itself from there.

```
common/            files shared by every host (user, SSH, update policy)
hosts/<name>/      Containerfile + host-only files
```

| Host | Image | Base |
|---|---|---|
| mephisto (Oracle Cloud, ARM) | `ghcr.io/abhayprabhakarannair/furnace/mephisto` | AlmaLinux 10 bootc |

**No secrets in this repo.** It is public. Logins and keys are created on the machine and live in `/etc`, `/var` or `/home`, which persist across image updates.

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

Nothing reaches a machine unless it passes:

1. **gitleaks** scans the repo's whole history for secrets (tokens, private keys, passwords). This repo is public: a leaked secret is readable by anyone.
2. **`bootc container lint --fatal-warnings`** (last line of each Containerfile): bootc's own image checks; any warning fails the build.
3. **`tests/check-image.sh`**, run inside the built image: login rules (abhay only, key only, no root), SSH config, services enabled on boot, valid unit files, required tools.
4. **`hosts/<name>/files/usr/lib/furnace/check-host.sh`**: checks for that machine only (update schedule, serial console, its packages).

Run them locally before pushing:

```sh
podman build -f hosts/mephisto/Containerfile -t localhost/furnace-mephisto:test .
podman run --rm -v ./tests:/tests:ro,Z localhost/furnace-mephisto:test /tests/check-image.sh
```

Pull requests run the same build and checks, but never publish.

## Publishing and housekeeping

- Each published image gets three tags: `latest`, the commit SHA, and `fp-<fingerprint>` (a hash of every installed package version plus this host's files). A build whose fingerprint is already published is skipped, so machines don't download or reboot for nothing.
- GHCR keeps the 10 newest versions; older ones are deleted after each publish.
- Every action and the gitleaks image are pinned to an exact commit or digest. Dependabot opens a PR when they have a new release.

## Installing on an existing VM (what was done for mephisto)

This **wipes the current OS**. Home directories and data on the old system are not kept.

```sh
sudo podman run --rm --privileged --pid=host \
  -v /dev:/dev -v /var/lib/containers:/var/lib/containers -v /:/target \
  --security-opt label=type:unconfined_t \
  ghcr.io/abhayprabhakarannair/furnace/mephisto:latest \
  bootc install to-existing-root --acknowledge-destructive --cleanup \
    --root-ssh-authorized-keys /target/home/abhay/.ssh/authorized_keys
sudo reboot
```

After the first boot:

```sh
ssh root@<public-ip>      # root gets the key passed above
passwd abhay              # gives abhay a password, so sudo works
tailscale up              # prints a login link; open it to add the machine to the tailnet
```

Rescue: Oracle Console → Instance → Console connection (serial console on `ttyAMA0`).
