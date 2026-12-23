# Building Shotbetter

Shotbetter is a fork of Shotwell 0.10.1, the last GTK2-based Shotwell
release. It is written in Vala and needs several libraries whose modern
versions have incompatible APIs, so the build uses a self-contained legacy
toolchain in the sibling directory `../shotbetter-buildenv`.

## Build environment setup

A fresh checkout does not contain the legacy toolchain. Before the first
build, install the system development packages listed under
[Dependencies](#dependencies), then download the pinned
`shotbetter-buildenv-debian13-x86_64.tar.xz` asset from the
[buildenv-v1 release](https://git.lakiweb.net/laki/shotbetter/releases/tag/buildenv-v1)
and extract it **next to** the source directory. This is a separate toolchain
asset, not part of a Shotbetter application release.

```sh
cd /path/to/shotbetter
tar -C .. -xJf /path/to/shotbetter-buildenv-debian13-x86_64.tar.xz
```

Use the version shown on the release page. The archive extracts as
`shotbetter-buildenv`, so the result must be:

```text
/path/to/shotbetter/
/path/to/shotbetter-buildenv/valac
/path/to/shotbetter-buildenv/sysroot/
```

The extracted directory is ignored by this repository and can be reused for
later builds. To keep it elsewhere, set `SHOTBETTER_BUILDENV` to the directory
containing `valac` and `sysroot`.

## Quick build

```sh
./build.sh
```

This produces the `shotbetter` binary in this directory and the video
thumbnailer at `thumbnailer/shotbetter-video-thumbnailer`.

To clean or rebuild:

```sh
./build.sh clean
./build.sh
```

To install into a staging directory (useful for packaging):

```sh
make install DESTDIR=/tmp/shotbetter-stage PREFIX=/usr \
    DISABLE_ICON_UPDATE=1 DISABLE_DESKTOP_UPDATE=1
```

## Running from the build directory

The binary is relocatable, but it still needs the private `libgee.so.2` from
the build environment while running from the source tree:

```sh
HOME=/home/laki DISPLAY=:1 \
LD_LIBRARY_PATH=../shotbetter-buildenv/sysroot/lib \
./shotbetter --datadir="$HOME/.shotbetter-dev"
```

`--datadir` keeps a separate photo database so a development build does not
touch your normal library. Omit it to use `~/.shotbetter`.

## Dependencies

The build environment contains Vala 0.56, libgee 0.6.8 and the old
development headers. The system needs the GTK2, GLib/GIO, GStreamer 1.0,
GExiv2, SQLite, libexif, libxml2 and gudev development packages.

On Debian or Ubuntu:

```sh
sudo apt install build-essential pkg-config libgtk2.0-dev libglib2.0-dev \
    libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libgexiv2-dev \
    libsqlite3-dev libexif-dev libxml2-dev libgudev-1.0-dev libgphoto2-dev \
    libraw-dev libcairo2-dev libcairo-gobject2 libjson-glib-dev
```

On Fedora:

```sh
sudo dnf install gcc make pkgconf gtk2-devel glib2-devel \
    gstreamer1-devel gstreamer1-plugins-base-devel libgexiv2-devel \
    sqlite-devel libexif-devel libxml2-devel libgudev-devel \
    libgphoto2-devel LibRaw-devel cairo-devel cairo-gobject-devel json-glib-devel
```

On Arch:

```sh
sudo pacman -S base-devel pkgconf gtk2 glib2 gstreamer gst-plugins-base \
    gexiv2 sqlite libexif libxml2 libgudev libgphoto2 libraw cairo json-glib \
    libsoup3 glib-networking
```

The application's plugin store needs `libsoup-3.0` and `glib-networking` for
HTTPS.  Plugins and their ML helpers are built from the separate
`shotbetter-plugins` repository, not from this checkout.  Building the optional
face, label and ONNX OCR helpers there needs OpenCV 4 and, for the last two,
the ONNX Runtime development files.  End users do not need these build
dependencies: the store offers a lean download that uses the system libraries
and a self-contained download that includes them.  The Tesseract OCR plugin
only needs the system `tesseract-ocr` package and its language data.

## Build environment

The `shotbetter-buildenv` directory contains:

- Vala 0.56, extracted from Debian packages
- libgee 0.6.8, built from source because current distributions only carry
  the incompatible 0.8 API
- the development headers that are no longer packaged by current releases
- a `valac` wrapper that points the compiler at the bundled VAPI files

Everything is kept outside the system directories, so building does not
install anything globally. The release build environment tarball is written
to `dist/` by `packaging/build-packages.sh`.

## Packaging

```sh
./packaging/build-packages.sh
```

The script builds and stages everything and writes these files to `dist/`:

- `shotbetter_<version>-<release>_<arch>.deb`
- `shotbetter-<version>-<release>.<arch>.rpm`
- `shotbetter-<version>-<arch>.AppImage`
- `shotbetter-<version>-linux-<arch>.tar.gz`
- `shotbetter-<version>-source.tar.gz`
- `shotbetter-<version>-offline-installer-<arch>.tar.gz`
- `shotbetter-<version>-portable-runtime-<arch>.tar.gz`
- `shotbetter-<version>-buildenv-<arch>.tar.xz`

The default version comes from the `Makefile` and the release number defaults
to 1. Release builds override both:

```sh
SHOTBETTER_VERSION=0.1.0 SHOTBETTER_RELEASE=alpha ./packaging/build-packages.sh
```

`SHOTBETTER_VERSION` is exported so the `Makefile` compiles the same version
into the application.

The AppImage is built from the portable runtime bundle, so it contains every
library it needs. It requires `appimagetool`; `packaging/make-appimage.sh`
prints the download command when the tool is missing, and
`packaging/build-packages.sh` skips it with a warning in that case.

The binary and thumbnailer are linked with an
`$ORIGIN/../lib/shotbetter` runpath, and `libgee.so.2` is installed in
`/usr/lib/shotbetter`, so the packages do not need to modify the system
loader configuration.

## Continuous integration and releases

GitHub-hosted Actions build and publish releases from `v*` tags.  The legacy
Vala 0.56 / libgee 0.6 toolchain is downloaded from the pinned `buildenv-v1`
release asset and verified against `packaging/buildenv.sha256`; the build runs
in a Debian 13 container.  The workflow produces the `.deb`, `.rpm`, AppImage,
portable, runtime, source and offline-installer tarballs plus `SHA256SUMS`.
See `CI.md` for the one-time asset upload and release instructions.

The Gitea instance at `git.lakiweb.net` remains the development remote.  Its
self-hosted runner executes unit tests and repository hygiene checks directly
on the development machine.  It must not run untrusted pull-request code, so
Gitea PRs are reviewed and tested by the maintainer; GitHub PRs use hosted
runners.

Gitea repository configuration (Settings → Actions):

- **Variable** `SHOTBETTER_BUILDENV` — absolute path to the directory that
  contains `valac` and `sysroot/`, for example
  `/home/laki/Other/Programs/shotbetter-buildenv`.
- **Secret** `RELEASE_TOKEN` — an access token with `write:repository` scope.
  The lightweight Gitea release-mirror workflow uses it to publish the assets
  that GitHub built.  It no longer compiles releases on the local machine.

```sh
git tag -a v0.1.0-alpha -m "Shotbetter 0.1.0 Alpha"
git push github main v0.1.0-alpha
git push origin main v0.1.0-alpha
```

Tag `v0.1.0-alpha` means version `0.1.0` and release `alpha`, and is
published as a prerelease. `v0.2.0` means version `0.2.0` and release `1`.

`CI.md` is the day-to-day guide: cutting a release, dry runs, the Gitea
mirror, runner operations and troubleshooting.

## Notes for future work

- Plugins are no longer built or installed with the application.  They live in
  the separate `shotbetter-plugins` repository and are installed by the
  in-application plugin store.  See `../shotbetter-plugins/GUIDE.md` for the
  plugin-development guide.
- Shotbetter source code, documentation, translations and scripts are licensed
  under the GNU GPL, version 3 or later; this is a conversion of the original
  LGPL-2.1-or-later notices under LGPL 2.1 section 3. Keep the original
  copyright notices in source files. Fork attribution lives in `NOTICE`,
  `AUTHORS` and `MAINTAINERS`. Third-party icons remain CC BY-SA 3.0.
- Configuration is stored in `~/.config/shotbetter/settings.ini`.
  Shotbetter does not use GConf; settings are kept in a small GLib keyfile
  store.
- The legacy web-publishing plugins have been removed. Sharing uses the
  system email composer, KDE Connect (when installed), or installed
  applications instead.
- RAW support is disabled. RAW files are skipped during import and RAW rows
  from older libraries are left out of the collection. The old LibRaw
  bindings do not work reliably with current LibRaw releases.
- Video support was ported from GStreamer 0.10 to GStreamer 1.0 and is only
  lightly tested.

## Installing on another machine

The easiest option is the self-contained runtime bundle:

```text
dist/shotbetter-<version>-portable-runtime-x86_64.tar.gz
```

It contains the application, plugins, GTK2, GdkPixbuf loaders, GStreamer
plugins, libgphoto2 drivers, a private glibc and every shared library it
needs. Copy it to the other machine, extract it, and run:

```sh
tar -xzf shotbetter-0.1-portable-runtime-x86_64.tar.gz
./shotbetter-0.1/shotbetter
```

`./shotbetter-0.1/install.sh` links the launcher into `~/.local/bin` and
installs a desktop entry. Nothing is compiled and no packages are installed;
the bundle is about 110 MB compressed and works on older x86_64 distributions
as long as the kernel is 3.2 or newer. The optional face/label helpers are
external programs and are not bundled.

If the target is not x86_64, or you prefer a normal installation, use the
offline installer below, which builds against the target machine.

`./packaging/build-packages.sh` also writes an offline installer bundle:

```text
dist/shotbetter-<version>-offline-installer-x86_64.tar.gz
```

Copy that file to the other machine, extract it, and run the installer:

```sh
tar -xzf shotbetter-0.1-offline-installer-x86_64.tar.gz
./shotbetter-0.1-offline-installer-x86_64/install.sh
```

It installs the build dependencies with the system package manager, compiles
against that machine's libraries (so older glibc/library versions are fine),
and installs into `~/.local` without needing sudo for the install. Use
`--system` for `/usr` or `--prefix DIR` for another location; `--skip-deps`
skips the package-manager step. The bundled `.deb` and portable tarball are
built against this machine's libraries and are only suitable for systems with
compatible glibc and package names.

## Tests

The pure-logic tests cover query normalization, sensitivity thresholds,
float32 embedding encoding, the int64-keyed containers, index maintenance and
match selection. They need only Vala, libgee and SQLite and do not start a GUI
or open a library:

```sh
./build.sh test
```

The runner is `tests/run-tests.sh`. It uses `../shotbetter-buildenv` when
present and otherwise falls back to the system `valac` with `gee-0.8`.
`.gitea/workflows/ci.yml` runs the same suite plus a few repository checks.

Integration tests drive the built binary and cover the schema upgrade path and
a real import. They need a display (or `xvfb-run`), `python3`, and a built
`./shotbetter`:

```sh
./build.sh check-integration
```

The migration fixture is a schema-version-12 database created by
`tests/fixtures/make-old-v12.py`; the test asserts that the upgrade preserves
rows and adds the newer columns/tables. The import test runs
`shotbetter --import DIR` and checks the catalogue row and generated thumbnails.
