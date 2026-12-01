# Building Shotbetter

Shotbetter is a fork of Shotwell 0.10.1, the last GTK2-based Shotwell
release. It is written in Vala and needs several libraries whose modern
versions have incompatible APIs, so the build uses a self-contained legacy
toolchain in the sibling directory `../shotbetter-buildenv`.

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
    gstreamer1-devel gstreamer1-plugins-base-devel gexiv2-devel \
    sqlite-devel libexif-devel libxml2-devel libgudev-devel \
    libgphoto2-devel LibRaw-devel cairo-devel cairo-gobject-devel json-glib-devel
```

On Arch:

```sh
sudo pacman -S base-devel pkgconf gtk2 glib2 gstreamer gst-plugins-base \
    gexiv2 sqlite libexif libxml2 libgudev libgphoto2 libraw cairo json-glib
```

The optional face recognition helper needs OpenCV 4 development headers and
the core, imgproc, imgcodecs, objdetect, dnn and flann modules. Install
`libopencv-dev` on Debian/Ubuntu, `opencv-devel` on Fedora, or `opencv` on
Arch. If OpenCV is not present, `./build.sh all` still builds the Vala plugin
but skips the helper and face recognition reports no results at runtime.

The optional `shotbetter-ocrd` ONNX OCR helper needs OpenCV (core, imgproc and
imgcodecs) and the ONNX Runtime development files. On Debian/Ubuntu install
`libopencv-dev` and `libonnxruntime-dev` when your distribution provides them;
otherwise build/install ONNX Runtime yourself. Neither the Vala build nor the
OCR plugin depends on those libraries: when they are missing the helper is
skipped and the ONNX OCR plugin reports itself unavailable. The Tesseract OCR
plugin only needs the system `tesseract-ocr` package and its language data.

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
to 3. Release builds override both:

```sh
SHOTBETTER_VERSION=0.2.0 SHOTBETTER_RELEASE=1 ./packaging/build-packages.sh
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

CI runs on a self-hosted Gitea Actions runner on the development machine, not
on the Gitea server. The runner executes jobs directly on the host (host
mode), so it reuses the installed development packages and the
`shotbetter-buildenv` directory. Register it with a repository runner token
from **Settings → Actions → Runners**:

```sh
./tools/setup-gitea-runner.sh <registration-token>
```

The runner is labelled `debian-trixie` and installed as a systemd user
service. The scripts check that the build environment exists before building.

Repository configuration (Settings → Actions):

- **Variable** `SHOTBETTER_BUILDENV` — absolute path to the directory that
  contains `valac` and `sysroot/`, for example
  `/home/laki/Other/Programs/shotbetter-buildenv`. The workflows pass it to
  `build.sh` and `tests/run-tests.sh`.
- **Secret** `RELEASE_TOKEN` — an access token with `write:repository` scope.
  The release workflow uses it to create the release and upload assets. Any
  Gitea token belonging to a user who can push to the repository works.

`ci.yml` runs the unit tests and repository hygiene checks on every branch
push. Pull requests are deliberately not built because host-mode jobs run
untrusted code as your user.

`release.yml` triggers on `v*` tags (or manually with an existing tag). It
runs the tests, builds every package, and creates or updates the Gitea
release with the `.deb`, `.rpm`, `.AppImage`, portable tarball, source
tarball and offline installer attached. Tag `v0.2.0` means version `0.2.0`
and release `1`; `v0.2.0-2` means version `0.2.0` and release `2`.

```sh
git tag -a v0.2.0 -m "Shotbetter 0.2.0"
git push origin main --tags
```

The workflow needs network access to GitHub only once, to cache
`appimagetool` under `~/.cache/shotbetter-ci/`.

`CI.md` is the day-to-day guide: cutting a release, re-running one, runner
operations and troubleshooting.

## Notes for future work

- Plugins are built and installed with the application.  See
  `plugins/GUIDE.md` for the complete plugin-development guide and
  `plugins/shotbetter-label-analysis/` for a media-analysis plugin.
- The original source is licensed under the LGPL 2.1 or later. Keep the
  original copyright notices in source files. Fork attribution lives in
  `NOTICE`, `AUTHORS` and `MAINTAINERS`.
- Configuration is stored in `~/.config/shotbetter/settings.ini`. The old
  GConf backend has been replaced with a small GLib keyfile store.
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
