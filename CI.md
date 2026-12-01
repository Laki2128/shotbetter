# CI and releases on Gitea

This repository is hosted at `git.lakiweb.net` and uses Gitea Actions for
testing and for publishing release builds. The Gitea server only stores the
repository and the release assets; every job runs on the development machine
through a self-hosted runner.

```
laptop                        git.lakiweb.net
┌───────────────────────┐     ┌──────────────────────┐
│ gitea-runner service  │────▶│ Actions queue        │
│  build + package      │◀────│ logs / run status    │
│  tests                │     │                      │
└──────────┬────────────┘     │ releases + assets    │
           └─────────────────▶│ (deb, rpm, AppImage) │
                              └──────────────────────┘
```

Everything below has already been set up. The "One-time setup" section is
there for rebuilding the machine or adding another runner.

## Day-to-day use

### Pushing changes

Commit and push as usual:

```sh
git add -A
git commit -m "Describe the change"
git push origin main
```

Every branch push starts the **CI** workflow (`.gitea/workflows/ci.yml`):

1. **Unit tests** — `./tests/run-tests.sh` with the legacy toolchain.
2. **Repository hygiene** — shell syntax, no committed build products, no
   merge conflict markers.

Watch it under **Actions** in the repository, or from the command line:

```sh
curl -s -u laki:TOKEN \
  https://git.lakiweb.net/api/v1/repos/laki/shotbetter/actions/runs \
  | jq -r '.workflow_runs[] | "\(.id) \(.name) \(.status) \(.conclusion // "-")"'
```

CI does **not** run for pull requests. The runner executes jobs directly on
the machine, as your user, so running untrusted fork code would be unsafe.

### Cutting a release

Releases are driven entirely by tags. You do not edit the version in the
`Makefile`; the tag overrides it during the release build.

Pick the next version and tag it:

```sh
git tag -a v0.2.0 -m "Shotbetter 0.2.0"
git push origin main --tags
```

The tag is parsed as follows:

| Tag             | Package version | Package release |
|-----------------|-----------------|-----------------|
| `v0.2.0`        | `0.2.0`         | `1`             |
| `v0.2.0-2`      | `0.2.0`         | `2`             |
| `v0.1.1-rc1`    | `0.1.1`         | `rc1`           |

Use the `-N` suffix when only packaging changed and the application version
stays the same, for example `v0.2.0-2`.

The **Release** workflow (`.gitea/workflows/release.yml`) then:

1. runs the unit tests,
2. builds the application and every plugin from a clean tree,
3. produces the `.deb`, `.rpm`, self-contained `.AppImage`, portable tarball,
   source tarball and offline installer,
4. creates (or updates) the Gitea release and uploads the files.

A release usually takes 10–20 minutes, dominated by the Vala compile. The
workflow has a 180 minute timeout.

The finished release appears at:

```
https://git.lakiweb.net/laki/shotbetter/releases/tag/<tag>
```

### Rebuilding a release without a new tag

Open **Actions → Release → Run workflow**, enter an existing tag (for example
`v0.2.0`) and start it. The workflow checks out that tag and rebuilds it.

If assets with the same name already exist on the release, the upload step
skips them. To replace an asset, delete it from the release page first, then
run the workflow again.

To retag a release that never published successfully, delete the old tag and
push the new one:

```sh
git tag -d v0.2.0
git push origin :refs/tags/v0.2.0
git tag -a v0.2.0 -m "Shotbetter 0.2.0"
git push origin v0.2.0
```

If a release was already created for the old tag, delete the release in the
Gitea UI before retagging, otherwise the run will keep the existing release
metadata and skip the assets that are already attached.

### Installing a downloaded release

```sh
# Debian / Ubuntu
sudo apt install ./shotbetter_0.2.0-1_amd64.deb

# Fedora / RHEL
sudo dnf install ./shotbetter-0.2.0-1.x86_64.rpm

# AppImage (no installation, includes its runtime libraries)
chmod +x shotbetter-0.2.0-x86_64.AppImage
./shotbetter-0.2.0-x86_64.AppImage
```

The portable tarball is for a prefix install (`./install.sh`), and the
offline installer compiles against the target machine.

## Building a release locally

The workflow just calls the packaging script, so you can reproduce a release
by hand:

```sh
SHOTBETTER_VERSION=0.2.0 SHOTBETTER_RELEASE=1 \
  ./packaging/build-packages.sh
```

This requires `appimagetool` for the AppImage; the script prints the download
link when it is missing and otherwise skips the AppImage with a warning. All
output is written to `dist/`.

## Runner operations

The runner is a systemd user service on this machine:

```sh
systemctl --user status gitea-runner.service
systemctl --user restart gitea-runner.service
journalctl --user -u gitea-runner.service -f
```

Files:

| Path                                | Contents                          |
|-------------------------------------|-----------------------------------|
| `~/.local/bin/gitea-runner`         | Runner binary                     |
| `~/.config/gitea-runner/config.yaml`| Configuration                     |
| `~/.config/gitea-runner/.runner`    | Registration credentials (0600)   |
| `~/.config/systemd/user/gitea-runner.service` | Service unit            |
| `~/.cache/act/`                     | Per-job workspaces and caches     |

The runner advertises the labels `debian-trixie`, `linux` and `x64`; the
workflows use `runs-on: debian-trixie`. Its capacity is one job at a time, so
concurrent pushes queue instead of competing for CPU.

The runner must be able to see the legacy build environment. CI passes
`SHOTBETTER_BUILDENV` from the repository variable of the same name
(`/home/laki/Other/Programs/shotbetter-buildenv`).

### Re-registering or adding a runner

Create a registration token in **Settings → Actions → Runners → Create new
runner**, then run:

```sh
./tools/setup-gitea-runner.sh <registration-token>
```

The script downloads `gitea-runner` if needed, registers it with the
`debian-trixie` label, writes the service unit and enables it. Run it from a
terminal where `systemctl --user` works (a normal desktop session).

To update the runner binary, delete `~/.local/bin/gitea-runner` and re-run the
script with a new token, or set `GITEA_RUNNER_VERSION` to a specific release.

Verify registration:

```sh
curl -s -u laki:TOKEN \
  https://git.lakiweb.net/api/v1/repos/laki/shotbetter/actions/runners \
  | jq -r '.runners[] | "\(.name) \(.status)"'
```

### Repository settings

Under **Settings → Actions**:

- **Variables** — `SHOTBETTER_BUILDENV` (absolute path to the toolchain).
- **Secrets** — `RELEASE_TOKEN`, a token with the `write:repository` scope.
  It is only used to create the release and upload assets.

The release workflow fails with a clear message when either is missing.

### Server requirement

Release assets are limited by the Gitea attachment size. The server must have
at least the AppImage size available (the current AppImage is about 102 MB):

```ini
[attachment]
ENABLED = true
MAX_SIZE = 512
MAX_FILES = 20
```

The reverse proxy must allow the same body size; the current nginx block uses
`client_max_body_size 512m;`.

## GitHub mirror

The repository is also mirrored to `github.com/Laki2128/shotbetter` and
published with:

```sh
git push github main && git push github --tags
```

The `github` remote is a plain mirror; `origin` stays the Gitea remote and is
the upstream for `main`. GitHub runs `.github/workflows/ci.yml` on every branch
push, on pull requests and on manual dispatch.

GitHub-hosted runners are used there, so the workflow intentionally does **not**
try to build the application: the Vala 0.56 / libgee 0.6 / GTK2 toolchain in
`../shotbetter-buildenv` cannot be reproduced on a hosted image. It runs the
same two checks as the Gitea CI workflow:

1. **Unit tests** — `./tests/run-tests.sh` with the distribution toolchain
   (`valac` 0.56, `libgee-0.8`, `libsqlite3`) from Ubuntu 24.04. The test
   runner's `GEE_0_8` fallback keeps the suite compiling there.
2. **Repository hygiene** — shell syntax, no committed build products, no
   merge conflict markers.

Releases are still cut on Gitea only; there is no GitHub release workflow.

## Workflow files

| File                          | Trigger                      | Purpose                        |
|-------------------------------|------------------------------|--------------------------------|
| `.gitea/workflows/ci.yml`     | push to any branch, manual   | unit tests and hygiene checks  |
| `.gitea/workflows/release.yml`| `v*` tag, manual             | build packages and publish     |
| `.github/workflows/ci.yml`    | push, pull request, manual   | mirror of the Gitea CI checks  |

`packaging/build-packages.sh` is the single build entry point for the release
workflow; `packaging/make-appimage.sh` turns the portable runtime bundle into
the AppImage.

## Troubleshooting

**The run stays queued.** The runner is offline or busy. Check
`systemctl --user status gitea-runner.service` and the runner list in
**Settings → Actions → Runners**. Restart the service after a reboot or a
`gitea-runner` upgrade.

**`SHOTBETTER_BUILDENV is not set or has no valac`.** The repository variable
points at the wrong directory. It must contain `valac` and `sysroot/`.

**`No rule to make target 'shotbetter-plugin-dev-1.0.m4'`.** The m4 template
was removed from git or is still listed in `.gitignore`. It is a source file
and must stay tracked.

**`rpmbuild failed; skipping RPM package`.** The bundled `rpmbuild` in
`shotbetter-buildenv/sysroot/usr/bin` needs its library path:

```sh
S=../shotbetter-buildenv/sysroot
LD_LIBRARY_PATH="$S/usr/lib/x86_64-linux-gnu" RPM_CONFIGDIR="$S/usr/lib/rpm" \
  "$S/usr/bin/rpmbuild" --version
```

If it fails, reproduce the packaging script by hand and inspect
`dist/rpmbuild` for the generated spec and build root.

**AppImage is missing.** `appimagetool` was not found. The release workflow
downloads it to `~/.cache/shotbetter-ci/appimagetool`; for local builds set
`APPIMAGETOOL=/path/to/appimagetool`.

**The release step fails with HTTP 401 or 403.** `RELEASE_TOKEN` is missing or
lacks `write:repository`. Create a new token and update the secret.

**Uploads fail with HTTP 413.** Raise `[attachment] MAX_SIZE` in
`/etc/gitea/app.ini` and `client_max_body_size` in nginx, then restart Gitea.

**The log shows a failed checkout.** Every workflow uses a shallow checkout;
a slow or unstable connection can make `actions/checkout` fail. Re-run the
workflow. The release build itself does not need history — release notes come
from the Gitea API.

**Tags and versions do not match.** The application version is compiled in
from the tag (`SHOTBETTER_VERSION`), while an untagged local build uses
`VERSION` from the `Makefile`. A tag of `v0.2.0-2` produces package version
`0.2.0-2`, not `0.1`.

## Security notes

- Jobs run directly on this machine as the user that owns the runner. Only
  build branches and tags you trust; do not add a `pull_request` trigger
  without a container or a separate unprivileged machine.
- `RELEASE_TOKEN` is only exposed to release workflow steps. Keep the
  repository secret in Gitea, not in the workflow file.
- The runner credentials in `~/.config/gitea-runner/.runner` grant the ability
  to pick up jobs for this repository; keep the file mode `0600`.
