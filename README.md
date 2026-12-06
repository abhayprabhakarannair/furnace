# furnace

My machines' operating systems as [bootc](https://bootc-dev.github.io/bootc/) images.
Each host's OS is a `Containerfile`. GitHub Actions builds it, checks it and pushes it
to GHCR, and the machine updates itself from there.

```
common/            files shared by every host (user abhay, SSH keys and rules)
hosts/<name>/      Containerfile + host-only files (update schedule, console)
tests/             checks run on every image: check-image.sh + <host>.sh
docs/              runbooks and how the pipeline works
```

| Host | Image | Base | Runbook |
|---|---|---|---|
| mephisto (Oracle Cloud, ARM) | `ghcr.io/abhayprabhakarannair/furnace/mephisto` | AlmaLinux 10 bootc | [docs/mephisto.md](docs/mephisto.md) |

**Who can log in:** abhay only, with a key from `common/usr/share/ssh/authorized_keys/abhay` (laptop and phone, each labelled), only over Tailscale. Lost a device? Remove it from Tailscale first (cuts it off at once), then delete its key line in a PR.

**No secrets in this repo, and none in the images.** Both are public. Passwords, logins and tokens are set on the machine and live in `/etc` or `/var`, which persist across image updates.

## Changing a machine

1. Edit `hosts/<name>/Containerfile` (or files under `common/` or `hosts/<name>/files/`) on a branch and open a pull request. `main` is protected: changes land only through a PR whose checks passed.
2. After merge, Actions publishes `:latest` only if every check passed **and** the OS actually changed. A daily rebuild picks up AlmaLinux updates.
3. The machine installs it on its own schedule (see its runbook).

`/usr` is read-only and comes from the image: add packages in the Containerfile, not with `dnf install` on the machine.

Test locally before pushing:

```sh
podman build -f hosts/mephisto/Containerfile -t localhost/furnace-mephisto:test .
podman run --rm -v ./tests:/tests:ro,Z localhost/furnace-mephisto:test /tests/check-image.sh mephisto
```

Checks, publishing and housekeeping: [docs/pipeline.md](docs/pipeline.md).
