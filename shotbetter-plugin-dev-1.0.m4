prefix=_PREFIX_
exec_prefix=${prefix}
libdir=${exec_prefix}/_LIB_
includedir=${prefix}/include

Name: Shotbetter Plugin Development
Description: Headers for building Shotbetter plugins
Requires: _REQUIREMENTS_
Version: _VERSION_
Cflags: -I${includedir}/shotbetter

