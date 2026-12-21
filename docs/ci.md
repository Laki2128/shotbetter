# CI and releases

Gitea Actions runs on a self-hosted host-mode runner on this machine
(`tools/setup-gitea-runner.sh`, label `debian-trixie`). The repository
variable `SHOTBETTER_BUILDENV` points at the legacy toolchain and
`RELEASE_TOKEN` is used by the release-mirror job. The Gitea CI workflow runs
the pure-logic tests and hygiene checks on branch pushes only; never add a
`pull_request` trigger, because host-mode jobs execute untrusted code as the
maintainer.

GitHub (`github` remote, `github.com/Laki2128/shotbetter`) is the public
release home. `.github/workflows/release.yml` builds all packages on a
GitHub-hosted `ubuntu-24.04` runner inside a Debian 13 container, using the
pinned `buildenv-v1` release asset verified by `packaging/buildenv.sha256`,
and publishes the GitHub release with `SHA256SUMS`.
`.gitea/workflows/release.yml` waits for that release and mirrors the verified
assets to Gitea. `packaging/make-appimage.sh` builds the AppImage from the
portable runtime bundle and needs `appimagetool`. See `BUILDING.md` for setup
and `CI.md` for the day-to-day guide. Keep the two CI workflows in step when
adding a check.
