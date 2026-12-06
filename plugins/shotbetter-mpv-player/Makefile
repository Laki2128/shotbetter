PLUGIN := shotbetter-mpv-player

SRC_FILES := \
	shotbetter-mpv-player.vala \
	MpvBackend.vala \
	MpvPlayer.vala

# gmodule-2.0 loads libmpv at runtime; gdk-x11-2.0 supplies the X11 window ID
# that mpv renders into.  No mpv headers or build-time library are required.
PKGS := gmodule-2.0 gdk-x11-2.0

EXTRA_DIST_FILES := README.md

include ../Makefile.plugin.mk
