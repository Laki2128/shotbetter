
# Generic plug-in Makefile for Shotbetter standard plugins.
#
# Requires PLUGIN and SRC_FILES be set to the name of the plugin binary (minus extension) and that 
# the directory is registered in plugins.mk.
#
# To use, include this file in each plug-in directory's Makefile after setting apropriate variables.
# Also be sure that each plug-in has a dummy_main() function to satisfy valac's linkage.
#
# NOTE: This file is called from the cwd of each directory, hence the relative paths should be
# read as such.

VALAC ?= valac
CC ?= cc
MAKE_FILES := Makefile ../Makefile.plugin.mk ../plugins.mk
HEADER_FILES := ../shotbetter-plugin-dev-1.0.vapi ../shotbetter-plugin-dev-1.0.h \
	../shotbetter-plugin-dev-1.0.deps

include ../plugins.mk

# automatically include shotbetter-plugin-dev-1.0's dependencies
# NOTE: This line will generate an error when running "make dist" from the master Makefile.
# It can be safely ignored.
PKGS := $(shell sed ':a;N;$$!ba;s/\n/ /g' ../shotbetter-plugin-dev-1.0.deps) $(PKGS)

# automatically include the shotbetter-plugin-dev-1.0 package as a local dependency
EXT_PKGS := $(PKGS) 
PKGS := shotbetter-plugin-dev-1.0 $(PKGS)

# automatically include the Resources.vala common file
SRC_FILES := ../common/Resources.vala $(SRC_FILES)

CFILES := $(notdir $(SRC_FILES:.vala=.c))
OFILES := $(notdir $(SRC_FILES:.vala=.o))

# Do not use the names CFLAGS/LDFLAGS here.  The top-level build passes CFLAGS
# on the command line, which would override a makefile assignment and strip the
# pkg-config include/library paths from plugins.
PLUGIN_C_FLAGS := `pkg-config --print-errors --cflags $(EXT_PKGS)` -nostdlib -export-dynamic $(PLUGIN_CFLAGS)
PLUGIN_LINK_FLAGS := `pkg-config --print-errors --libs $(EXT_PKGS)` $(PLUGIN_LDFLAGS)
DEFINES := -D_VERSION='"$(PLUGINS_VERSION)"' -DGETTEXT_PACKAGE='"shotbetter"'

all: $(PLUGIN).so

.stamp: $(SRC_FILES) $(MAKE_FILES) $(HEADER_FILES)
	$(VALAC) -g --enable-checking --enable-deprecated --fatal-warnings --save-temps --compile \
		--vapidir=../ $(foreach pkg,$(PKGS) $(EXTRA_VALA_PKGS),--pkg=$(pkg)) \
		-X -I../.. -X -fPIC \
		$(foreach dfn,$(DEFINES),-X $(dfn)) \
		$(USER_VALAFLAGS) \
		$(SRC_FILES)
	@touch .stamp

$(CFILES): .stamp
	@

$(OFILES): %.o: %.c $(CFILES)
	$(CC) -c $(PLUGIN_C_FLAGS) $(DEFINES) -I../.. $(CFILES)

$(PLUGIN).so: $(OFILES)
	$(CC) $(PLUGIN_C_FLAGS) $(PLUGIN_LINK_FLAGS) $(OFILES) -I../.. -shared -o $@

.PHONY: cleantemps
cleantemps:
	@rm -f $(notdir $(SRC_FILES:.vala=.c)) $(notdir $(SRC_FILES:.vala=.o))
	@rm -f .stamp

.PHONY: clean
clean: cleantemps
	@rm -f $(PLUGIN).so $(OFILES) $(CFILES)

.PHONY: distclean
distclean: clean

.PHONY: listfiles
listfiles:
	@printf "plugins/$(PLUGIN)/Makefile $(foreach file,$(SRC_FILES),plugins/$(PLUGIN)/$(file)) "
	@printf "$(foreach rc,$(RC_FILES),plugins/$(PLUGIN)/$(rc)) "
	@printf "$(foreach file,$(EXTRA_DIST_FILES),plugins/$(PLUGIN)/$(file)) "

