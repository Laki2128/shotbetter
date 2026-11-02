PLUGIN := shotbetter-label-analysis

SRC_FILES := \
	shotbetter-label-analysis.vala

PKGS := gio-2.0 json-glib-1.0

# Plugin binaries are linked with -nostdlib and the host's loader resolves
# most symbols.  Keep json-glib in NEEDED so the plugin can parse helper output
# when it is loaded into the host process.
PLUGIN_LDFLAGS := -Wl,--no-as-needed -ljson-glib-1.0

include ../Makefile.plugin.mk
