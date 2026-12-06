# AGENTS.md: furnace

Instructions for coding agents (Claude Code, Codex, Antigravity and others) working in
this repo. Humans: see README.md and docs/.

## What this is

The operating systems of my machines, as [bootc](https://bootc-dev.github.io/bootc/)
images. CI builds and tests each image, then publishes it to GHCR, and the machine
updates itself from there (mephisto: Sundays 03:00 IST, with a reboot). **A merge to
`main` reaches a real machine as root.** Treat every change that way.

- `common/`: files for every host (user abhay, SSH rules, subuid/subgid).
- `hosts/<name>/Containerfile` and `hosts/<name>/files/`: one image per host. Today
  only `mephisto` (Oracle Cloud ARM VM, AlmaLinux 10 bootc).
- mephisto has greenboot: a new image that fails `required.d` checks 4 boots in a row (first try + 3 retries) is
  rolled back. Anything that could stop sshd or Tailscale at boot now triggers a rollback
  instead of a lockout. See docs/mephisto.md, *Boot health*.
- `tests/check-image.sh <host>`, plus `tests/<host>.sh`: run inside the built image,
  in CI.
- `.github/workflows/build.yml`: gitleaks → build → checks → fingerprint → publish
  (`main` only).
- `docs/`: runbook (`mephisto.md`) and pipeline (`pipeline.md`).
- The dev container where agents usually run is **not** here: it's in the dotfiles
  repo (`devcontainer/`). It depends on this repo for abhay's subuid range
  (1048576), podman, `podman-restart` and linger.

## Working rules

- **Public repo, public images.** Never commit secrets, tokens, private keys, IPs or
  passwords. Machine secrets live on the machine, in `/etc` or `/var`.
- **Work through PRs only.** `main` is protected and wants signed commits. Branch,
  push, open a PR, and wait for CI.
- **Merging:** merge your own PR (squash) once CI is green, without waiting for the
  owner. Big changes need the owner's OK first: say so in the PR and ping them
  instead of merging. Big means any of: CI, publishing or signing
  (`.github/`, keys, policy.json); rulesets, tokens or anyone's access; the dev
  container's sandbox; boot, kargs, users, SSH or the network setup; anything that
  changes how the owner works day to day; a redesign or a large rewrite. When unsure,
  treat it as big.
- On mephisto, commits are signed with its own `~/.ssh/github` key (GitHub signing
  key "mephisto").
- **CI decides.** A change is done when CI is green. If you couldn't test something,
  say so plainly in the PR instead of guessing. Prefer adding a check to
  `tests/` that fails without your fix, and show that it does.
- `/usr` comes from the image: add packages in the Containerfile, never with
  `dnf install` on the machine.
- **Files in `/etc`:** bootc keeps the machine's own copy of any file changed there,
  so a file you ship in `/etc` may never reach a machine that edited it. Prefer
  `/usr/lib` drop-ins (sysusers.d, tmpfiles.d, systemd unit drop-ins).
- systemd-sysusers doesn't fill `/etc/subuid` and `/etc/subgid`, so `common/` ships
  them for rootless podman.
- **The fingerprint** (`rpm -qa`, the base image digest, and the trees of `common/` and `hosts/<name>/`)
  decides whether a build publishes. Changes to docs, tests or the workflow publish
  nothing, by design. See `docs/pipeline.md` for its known gaps.
- Keep the last line of every Containerfile `bootc container lint --fatal-warnings`.
- Pin GitHub Actions by commit SHA and container images used in CI by digest.

## Testing locally

From the repo root (needs podman):

```sh
podman build -f hosts/mephisto/Containerfile -t localhost/furnace-mephisto:test .
podman run --rm -v ./tests:/tests:ro,Z localhost/furnace-mephisto:test /tests/check-image.sh mephisto
```

## Writing style (commits, PRs, docs, comments)

- Plain, short sentences; say what changed and why.
- Commit and PR titles: `<area>: <what>`, e.g. `mephisto: mask rpm-ostree-countme`.
- In the PR body: what changed, how it was tested (and what wasn't), and the steps
  to take on the machine after merging, if any.
- Comments explain *why*, next to the line they're about.
