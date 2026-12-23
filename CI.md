# CI and releases

Shotbetter is developed on Gitea at `git.lakiweb.net` and mirrored to
[GitHub](https://github.com/Laki2128/shotbetter).  GitHub-hosted Actions build
and publish releases.  Gitea Actions run the self-hosted tests and, after a
GitHub release appears, mirror its verified assets to Gitea.

```
                     GitHub-hosted runner (ubuntu-24.04 / debian:13 container)
                     ┌────────────────────────────────────────────────────┐
tag push ───────────▶│ tests → build .deb/.rpm/AppImage/tarballs →        │
                     │ SHA256SUMS → GitHub Release                        │
                     └───────────────────────────┬────────────────────────┘
                                                 │ verified download
laptop                                           ▼
┌───────────────────────┐     ┌──────────────────────────────────────────┐
│ gitea-runner service  │────▶│ Gitea Actions: mirror release + assets   │
│ unit tests + hygiene  │     │ github.com/Laki2128/shotbetter           │
└───────────────────────┘     └──────────────────────────────────────────┘
```

## Public project links

- Releases and downloads: <https://github.com/Laki2128/shotbetter/releases>
- Issues and pull requests: <https://github.com/Laki2128/shotbetter/issues>
- Development tracker: <https://git.lakiweb.net/laki/shotbetter/issues>

Issues and pull requests are enabled on both hosts.  GitHub pull requests run
on GitHub-hosted CI.  Gitea's runner executes directly on the maintainer's
machine, so Gitea pull requests are reviewed and tested by the maintainer
before merging; the Gitea CI workflow intentionally has no `pull_request`
trigger.

## Day-to-day use

### Pushing changes

Commit and push to both remotes:

```sh
git add -A
git commit -m "Describe the change"
git push origin main
git push github main
```

Every branch push starts Gitea **CI** (`.gitea/workflows/ci.yml`) and GitHub
**CI** (`.github/workflows/ci.yml`):

1. **Unit tests** — `./tests/run-tests.sh`.
2. **Repository hygiene** — shell syntax, no committed build products, no
   merge conflict markers.

The Gitea run uses the legacy toolchain from `SHOTBETTER_BUILDENV`.  The GitHub
run uses the distribution Vala and libgee 0.8 fallback and also runs for pull
requests from forks.

### Cutting a release

Releases are driven by tags.  The `Makefile` version is not edited for a
release; the tag supplies the application version and package revision.

```sh
git tag -a v0.1.0-alpha -m "Shotbetter 0.1.0 Alpha"
git push github main v0.1.0-alpha
git push origin main v0.1.0-alpha
```

| Tag             | Package version | Package release |
|-----------------|-----------------|-----------------|
| `v0.1.0-alpha`  | `0.1.0`         | `alpha`         |
| `v0.1.0`        | `0.1.0`         | `1`             |
| `v0.1.0-2`      | `0.1.0`         | `2`             |

A tag with a `-` suffix after the version is published as a GitHub
prerelease.

The GitHub **Release** workflow (`.github/workflows/release.yml`):

1. runs in a Debian 13 container on `ubuntu-24.04`;
2. downloads and SHA-256-verifies the pinned `buildenv-v1` toolchain asset;
3. runs the unit tests and builds the application;
4. produces the `.deb`, `.rpm`, AppImage, portable, runtime, source tarball,
   offline installer and `SHA256SUMS`;
5. creates or updates the GitHub release and uploads all assets.

A release usually takes 10–20 minutes, dominated by the Vala compile.  The
job has a 180 minute timeout and keeps the packages as workflow artifacts for
14 days.

The Gitea **Release mirror** workflow (`.gitea/workflows/release.yml`) waits
for the GitHub release, downloads every asset, checks `SHA256SUMS`, and creates
or updates the Gitea release.  It does not compile the application.

The pinned `buildenv-v1` toolchain release is mirrored separately by
`.gitea/workflows/buildenv-release.yml` when a `buildenv-v*` tag is pushed.
It downloads `shotbetter-buildenv-debian13-x86_64.tar.xz` from GitHub, checks
it against `packaging/buildenv.sha256`, and publishes the Gitea prerelease.

Finished releases appear at:

```
https://github.com/Laki2128/shotbetter/releases/tag/<tag>
https://git.lakiweb.net/laki/shotbetter/releases/tag/<tag>
```

### Rebuilding or dry-running a release

On GitHub open **Actions → Release → Run workflow**, enter an existing tag and
choose:

- `publish = false` to build and upload workflow artifacts only;
- `publish = true` to create or update the release.  Existing assets with the
  same name are replaced.

The Gitea mirror can also be started manually with an existing GitHub release
tag from **Actions → Release mirror → Run workflow**.

To retag a release that never published successfully, delete the tag on both
remotes, push it again, and delete the old GitHub release in the UI first if it
was already created.

### Installing a downloaded release

```sh
# Debian / Ubuntu
sudo apt install ./shotbetter_0.1.0-alpha_amd64.deb

# Fedora / RHEL
sudo dnf install ./shotbetter-0.1.0-alpha.x86_64.rpm

# AppImage (no installation, includes its runtime libraries)
chmod +x shotbetter-0.1.0-x86_64.AppImage
./shotbetter-0.1.0-x86_64.AppImage
```

The portable tarball is for a prefix install (`./install.sh`), and the offline
installer compiles against the target machine.

## GitHub release setup

The release workflow needs one repository release asset that is not committed
to git: the legacy Vala 0.56 / libgee 0.6 toolchain.  Package it from the build
machine and upload it once as `buildenv-v1`:

```sh
./packaging/make-buildenv-asset.sh
gh release create buildenv-v1 dist/shotbetter-buildenv-debian13-x86_64.tar.xz \
  --repo Laki2128/shotbetter \
  --title "Shotbetter build environment v1" \
  --notes "Legacy Vala 0.56 / libgee 0.6 toolchain used by the release workflow. Not a Shotbetter release." \
  --prerelease
git add packaging/buildenv.sha256 packaging/make-buildenv-asset.sh
git commit -m "Pin the release build environment"
```

The workflow downloads:

```
https://github.com/Laki2128/shotbetter/releases/download/buildenv-v1/shotbetter-buildenv-debian13-x86_64.tar.xz
```

and checks it against `packaging/buildenv.sha256`.  If the toolchain changes,
create `buildenv-v2`, update the URL in `.github/workflows/release.yml` and
commit the new checksum.  The toolchain contains distribution packages and
locally built libgee; keep the licences shipped with it when redistributing
the asset.  GitHub's built-in `GITHUB_TOKEN` publishes the release, so no
release secret is needed on GitHub.

Repository settings worth keeping set on GitHub: description and website,
topics, issues and pull requests enabled, and private vulnerability reporting
enabled under **Settings → Security**.

## Gitea mirror and self-hosted CI

Gitea remains the development remote.  The server only stores the repository
and release assets; jobs run on the development machine through a
self-hosted runner.

The mirror uses the `RELEASE_TOKEN` repository secret (an access token with
`write:repository` scope).  It is only exposed to the mirror step.  The server
must allow the largest asset and the reverse proxy must allow the same body
size:

```ini
[attachment]
ENABLED = true
MAX_SIZE = 512
MAX_FILES = 20
```

```nginx
client_max_body_size 512m;
```

### Runner operations

The runner is a systemd user service on this machine:

```sh
systemctl --user status gitea-runner.service
systemctl --user restart gitea-runner.service
journalctl --user -u gitea-runner.service -f
```

| Path                                | Contents                          |
|-------------------------------------|-----------------------------------|
| `~/.local/bin/gitea-runner`         | Runner binary                     |
| `~/.config/gitea-runner/config.yaml`| Configuration                     |
| `~/.config/gitea-runner/.runner`    | Registration credentials (0600)   |
| `~/.config/systemd/user/gitea-runner.service` | Service unit            |
| `~/.cache/act/`                     | Per-job workspaces and caches     |

The runner advertises `debian-trixie`, `linux` and `x64`.  It has capacity for
one job at a time.  Re-register with a fresh token:

```sh
./tools/setup-gitea-runner.sh <registration-token>
```

Under **Settings → Actions**, the repository variable `SHOTBETTER_BUILDENV`
must point at the directory containing `valac` and `sysroot/`, and
`RELEASE_TOKEN` must exist as a secret.

The self-hosted runner executes jobs directly as the maintainer, so never add
a `pull_request` trigger without moving it into an isolated container or
machine.

## Building a release locally

The GitHub-hosted workflow calls the same packaging scripts, so a release can
still be reproduced locally:

```sh
SHOTBETTER_VERSION=0.1.0 SHOTBETTER_RELEASE=alpha \
  ./packaging/build-packages.sh
```

`packaging/make-appimage.sh` needs `appimagetool`; the workflow downloads it to
`~/.cache/shotbetter-ci/appimagetool`.

## Workflow files

| File                           | Trigger                       | Purpose                                  |
|--------------------------------|-------------------------------|------------------------------------------|
| `.github/workflows/ci.yml`     | push, pull request, manual    | unit tests and hygiene on hosted runners |
| `.github/workflows/release.yml`| `v*` tag, manual              | build packages and publish on GitHub     |
| `.gitea/workflows/ci.yml`      | push to any branch, manual    | unit tests and hygiene on the local runner |
| `.gitea/workflows/release.yml` | `v*` tag, manual              | mirror verified GitHub assets to Gitea   |

## Troubleshooting

**The GitHub release job cannot download the build environment.** The
`buildenv-v1` release asset is missing or `packaging/buildenv.sha256` does not
match it.  Upload the asset created by `packaging/make-buildenv-asset.sh`.

**The Gitea mirror waits for 30 minutes.** Check that the GitHub release
workflow succeeded and that releases are public.  Start the mirror manually
once the GitHub release exists.

**The run stays queued on Gitea.** The runner is offline or busy.  Check
`systemctl --user status gitea-runner.service` and the runner list in
**Settings → Actions → Runners**.

**`SHOTBETTER_BUILDENV is not set or has no valac`.** The repository variable
points at the wrong directory.  For GitHub releases, check the buildenv asset
instead.

**`rpmbuild failed; skipping RPM package`.** The bundled `rpmbuild` in
`shotbetter-buildenv/sysroot/usr/bin` needs its library path:

```sh
S=../shotbetter-buildenv/sysroot
LD_LIBRARY_PATH="$S/usr/lib/x86_64-linux-gnu" RPM_CONFIGDIR="$S/usr/lib/rpm" \
  "$S/usr/bin/rpmbuild" --version
```

**AppImage is missing.** `appimagetool` was not found or failed.  Check the
workflow log and the `APPIMAGETOOL`/`APPIMAGE_RUNTIME_FILE` variables.

**Gitea release fails with HTTP 401 or 403.** `RELEASE_TOKEN` is missing or
lacks `write:repository`.

**Uploads fail with HTTP 413.** Raise `[attachment] MAX_SIZE` in
`/etc/gitea/app.ini` and `client_max_body_size` in nginx, then restart Gitea.

**Tags and versions do not match.** The application version is compiled in
from the tag (`SHOTBETTER_VERSION`), while an untagged local build uses
`VERSION` from the `Makefile`.
