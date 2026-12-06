# Pipeline: checks, publishing, housekeeping

Workflow: `.github/workflows/build.yml`. Pull requests run the same build and checks (including the signing test), but never publish or sign.

## Checks before publishing

Nothing reaches a machine unless it passes, in this order:

1. **gitleaks** scans the repo's whole history for secrets (tokens, private keys, passwords). This repo is public: a leaked secret is readable by anyone.
2. **`bootc container lint --fatal-warnings`** (last line of each Containerfile): bootc's own image checks; any warning fails the build.
3. **`tests/check-image.sh <host>`**, run inside the built image: login rules (only abhay, key only, no root), services enabled on boot, valid unit files, tools. Then **`tests/<host>.sh`**: that machine's own checks. A host without one fails.
4. **`tests/signing.sh`**: the signature policy accepts what we sign and rejects the rest.

## Publishing and signing

Two jobs. `mephisto` builds, checks and fingerprints the image with read-only access, on pull requests too. `publish` runs only on `main` (push, schedule, dispatch), only when the fingerprint changed. It is the only job that can write packages or read the signing key.

- **Hand-over:** `mephisto` saves the image it tested (`podman save`, uploaded as an artifact, kept one day) and `publish` loads and pushes that same image. A rebuild in `publish` would be a different image from the one that passed the checks. The pushed digest differs from the build's, because the registry copy is compressed; the layers are the same.
- **Order:** push the commit-SHA tag, **sign the digest** with cosign, verify (below), then move `latest`, then `fp-<fingerprint>` last. `fp-` is the "done" marker: if any step fails, the next run sees no `fp-` tag and publishes again. Machines only ever see `latest`, and only after it is signed and verified.
- **Tags:** `latest`, the commit SHA and `fp-<fingerprint>` (a hash of every installed package version, the base image digest, and `common/` and `hosts/<name>/`). Docs and READMEs are outside the fingerprint, so editing them publishes nothing. The image is rebuilt daily to pick up AlmaLinux updates; days with no package changes publish nothing.
- **Unchanged means** `fp-<fingerprint>` exists *and* has the same digest as `latest`. So a revert (back to a state whose `fp-` tag still exists) publishes again: it pushes the new build, and `latest` and `fp-` move to it.
- **Known gap:** the Tailscale and mise `.repo` files are fetched with `curl` in `hosts/mephisto/Containerfile`, so they are not in the fingerprint. A change at those URLs shows up only through the package versions it brings (`rpm -qa`).
- The GHCR package must stay public: machines pull without logging in.

### Signing

mephisto must only install images that `main` built. GitHub gives every branch's workflow `packages: write`, and bootc checks no signature by default, so the image is signed and mephisto is told to check.

- **Keys:** cosign key pair. The private key and its password are secrets (`COSIGN_PRIVATE_KEY`, `COSIGN_PASSWORD`) of the GitHub environment `release`, which only deploys from `main` (deployment branch policy), and only the `publish` job uses that environment. The public key is `common/usr/share/furnace/cosign.pub`, in the image.
- **Why a key, not keyless (Fulcio/OIDC):** containers/image (what skopeo and bootc use) can only match a Fulcio certificate by *email* (`subjectEmail`). A GitHub workflow's identity is a URI, so the policy can't pin it to `build.yml` on `main`.
- **Why cosign v2:** containers/image reads only the old format (a `sha256-<digest>.sig` tag next to the image). cosign v3 writes a new bundle format by default. The workflow pins cosign v2.6.6 and the installer action by SHA. No transparency log (`--tlog-upload=false`): the key is the trust anchor.
- **Policy on the machine:** `/etc/containers/policy.json` is the distro's `/usr/share/containers/policy.json` with two changes. It adds a `sigstoreSigned` entry for `ghcr.io/abhayprabhakarannair/furnace` that wants our key and the same repository name. And its top-level `default` is `reject`, with `insecureAcceptAnything` moved to each transport's `""` scope (`docker`, `containers-storage`, `oci`, …): every other image is accepted exactly as before, but `bootc switch --enforce-container-sigpolicy` refuses any policy whose top-level default is `insecureAcceptAnything`, whatever else it says. `/etc/containers/registries.d/furnace.yaml` turns on reading cosign signatures. A check in `tests/mephisto.sh` fails if the distro's policy changes, so the copy gets updated. Both files are new in `/etc` (the base image has none there), so they reach the machine unless it made its own copy; check with `sudo ostree admin config-diff | grep containers`. Don't edit them on the machine.
- **The policy only applies when asked:** a machine installed unsigned stays unverified until the one-time `bootc switch --enforce-container-sigpolicy` (see mephisto.md).
- **Tests:** `tests/signing.sh` runs in every build, pull requests included. It starts a local registry (pinned by digest), pushes a signed and an unsigned image, and copies them with the image's own skopeo and shipped policy (furnace entry renamed to the local registry). It expects: signed image accepted with its key; unsigned rejected; the same signed image rejected under the shipped key. `publish` then pulls the real digest from GHCR with that skopeo, before `latest` moves.
- **Rotating the key:** (1) make a new pair (`cosign generate-key-pair`), commit the new public key beside the old (`cosign-2.pub`), change the policy entry to `keyPaths` with both, update the policy check in `tests/mephisto.sh`; publish (still signed with the old key) and let mephisto update. (2) Replace both `release` secrets with the new pair (`gh secret set --env release`). (3) After mephisto has installed an image signed with the new key, drop the old key from the policy in a later image. Never drop the old key before every machine has the image with both: it couldn't verify its next update.
- **Not covered:** anyone who can merge to `main`, agents included, can publish, and so can anyone who can change the `release` environment or its secrets. Signing stops branch workflows and anything else that bypasses `main`; it doesn't make a bad merge safe, so CI and review on the PR still matter.

## Housekeeping

- GHCR keeps the 20 newest versions (about 10 images: each signature is a version too); older ones are deleted after each publish. If GHCR can't be asked whether a tag exists (rate limit, outage), the job fails instead of publishing again.
- Every action and the gitleaks image are pinned to an exact commit or digest. Dependabot opens a PR when an action has a new release; the gitleaks digest (`GITLEAKS` in the workflow) is updated by hand.

## Adding a login user later

bootc keeps a machine's own copy of any `/etc` file changed there. `/etc/shadow` changes as soon as you set a password, so a login user added by a later image gets no shadow line, and its logins fail ("could not obtain user info"). Fix it once on the machine:

```sh
sudo sh -c 'echo "NAME:!*:::::::" >> /etc/shadow; echo "NAME:!::" >> /etc/gshadow'
```

Service users (for containers etc.) don't log in, so they don't need this.

The image makes homes with tmpfiles, not `useradd`, so they get no `/etc/skel` files and SSH login shells never load `~/.bashrc` (dotfiles ships `.bash_profile` for this). Test a login PATH with `env -i HOME=... bash -lic`: a plain `ssh host cmd` does load `~/.bashrc`, so it hides the gap.
