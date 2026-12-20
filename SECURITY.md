# Security policy

Please report vulnerabilities privately to the maintainer,
laki <mail@lakiweb.net>, or use GitHub's private vulnerability reporting on
[Laki2128/shotbetter](https://github.com/Laki2128/shotbetter/security/advisories/new).
Do not open a public issue for a vulnerability or include personal photos,
library files or unredacted logs in a report.

Shotbetter processes photos and plugins locally. Relevant issues include unsafe
plugin archive handling, path traversal during import/export, local privilege
problems in packaging scripts, and unintended network access. The application
does not run a remote service; reports about third-party plugins should also
be sent to their authors.

The latest release on GitHub is the supported version. Fixes are prepared
privately and published with a new release tag.
