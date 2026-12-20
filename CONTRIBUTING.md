# Contributing to Shotbetter

Shotbetter is maintained by laki <mail@lakiweb.net>. Thanks for helping!

## Reporting a bug

Open an issue on [GitHub](https://github.com/Laki2128/shotbetter/issues) (or
the [Gitea tracker](https://git.lakiweb.net/laki/shotbetter/issues)) and use
the bug report template. Please include:

- Shotbetter version (see **Help > About**), distribution and desktop.
- What you did, what happened and what you expected.
- A support log saved with **Help > Save Support Log...**, for crashes or
  import, playback and analysis problems.

The saved log is privacy-filtered: paths, image file names and map coordinates
are replaced by placeholders. Do not attach original photos or your `photo.db`
unless you have checked that they contain nothing private.

For security problems, follow [SECURITY.md](SECURITY.md) instead of opening a
public issue.

## Submitting a pull request

- Keep changes focused and follow the existing GTK2, Vala 0.56 and libgee 0.6
  style; do not modernise the stack as part of a fix.
- Add or update tests for pure logic, database migrations and log privacy.
- Run `./build.sh all`, `./build.sh test` and, for UI or import changes,
  `tools/check-menus.py` and `./build.sh check-integration` when you can.
- Describe the user-visible change and how you tested it.
- Contributions are accepted under the GNU General Public License, version 3
  or later, matching the rest of the project.

GitHub pull requests are tested on GitHub-hosted runners. The Gitea runner
runs directly on the maintainer's machine, so Gitea pull requests are reviewed
and tested by the maintainer before merging. Opening an issue first for larger
changes is appreciated.
