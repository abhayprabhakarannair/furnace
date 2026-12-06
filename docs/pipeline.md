# Pipeline: checks, publishing, housekeeping

Workflow: `.github/workflows/build.yml`. Pull requests run the same build and checks, but never publish.

## Checks before publishing

Nothing reaches a machine unless it passes, in this order:

1. **gitleaks** scans the repo's whole history for secrets (tokens, private keys, passwords). This repo is public: a leaked secret is readable by anyone.
2. **`bootc container lint --fatal-warnings`** (last line of each Containerfile): bootc's own image checks; any warning fails the build.
3. **`tests/check-image.sh <host>`**, run inside the built image: login rules (only abhay, key only, no root), services enabled on boot, valid unit files, tools. Then **`tests/<host>.sh`**: that machine's own checks. A host without one fails.

## Publishing

- Each published image gets three tags: `latest`, the commit SHA, and `fp-<fingerprint>` (a hash of every installed package version plus `common/` and `hosts/<name>/`). A build whose fingerprint is already published is skipped, so machines don't download or reboot for nothing. Docs and READMEs are outside the fingerprint, so editing them publishes nothing.
- The image is rebuilt daily to pick up AlmaLinux updates; days with no package changes publish nothing.
- Known gap (see TODO.md): going back to an earlier state (a revert) publishes nothing, because that fingerprint's tag still exists, so `latest` stays on the newer image. Until it's fixed: roll back on the machine (`sudo bootc rollback`), or make the revert also change a file under `hosts/` or `common/` (a comment will do), which gives it a new fingerprint.
- The GHCR package must stay public: machines pull without logging in.

## Housekeeping

- GHCR keeps the 10 newest versions; older ones are deleted after each publish.
- Every action and the gitleaks image are pinned to an exact commit or digest. Dependabot opens a PR when an action has a new release; the gitleaks digest (`GITLEAKS` in the workflow) is updated by hand.

## Adding a login user later

bootc keeps a machine's own copy of any `/etc` file changed there. `/etc/shadow` changes as soon as you set a password, so a login user added by a later image gets no shadow line, and its logins fail ("could not obtain user info"). Fix it once on the machine:

```sh
sudo sh -c 'echo "NAME:!*:::::::" >> /etc/shadow; echo "NAME:!::" >> /etc/gshadow'
```

Service users (for containers etc.) don't log in, so they don't need this.

The image makes homes with tmpfiles, not `useradd`, so they get no `/etc/skel` files and SSH login shells never load `~/.bashrc` (dotfiles ships `.bash_profile` for this). Test a login PATH with `env -i HOME=... bash -lic`: a plain `ssh host cmd` does load `~/.bashrc`, so it hides the gap.
