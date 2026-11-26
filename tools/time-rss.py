#!/usr/bin/env python3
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
