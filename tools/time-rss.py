#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

"""Run a command and report its peak RSS without GNU time.

Usage: time-rss.py COMMAND [ARGS...]

Prints ``MAX_RSS_KB=<kibibytes>`` to stderr after the command exits and
propagates the command's exit status.  Used by tools/perf-bench.sh on systems
that do not ship /usr/bin/time.
"""

import resource
import subprocess
import sys


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2

    completed = subprocess.run(sys.argv[1:])
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    print("MAX_RSS_KB=%d" % usage.ru_maxrss, file=sys.stderr)
    return completed.returncode


if __name__ == "__main__":
    sys.exit(main())
