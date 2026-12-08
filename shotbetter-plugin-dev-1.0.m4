prefix=_PREFIX_
exec_prefix=${prefix}
libdir=${exec_prefix}/_LIB_
datarootdir=${prefix}/share
includedir=${prefix}/include
vapidir=${datarootdir}/vala/vapi

Name: Shotbetter Plugin Development
Description: Headers and Vala API for building Shotbetter plugins
Requires: _REQUIREMENTS_
Version: _VERSION_
Cflags: -I${includedir}/shotbetter
