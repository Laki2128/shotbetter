
PLUGIN_INTERFACES := \
	src/plugins/SpitInterfaces.vala \
	src/plugins/AnalysisInterfaces.vala \
	src/plugins/ViewInterfaces.vala \
	src/plugins/TransitionsInterfaces.vala \
	src/plugins/VideoInterfaces.vala

PLUGIN_PKG_REQS := \
	gobject-2.0 \
	glib-2.0 \
	gdk-2.0 \
	gtk+-2.0

PLUGIN_VAPI := sdk/shotbetter-plugin-dev-1.0.vapi
PLUGIN_HEADER := $(PLUGIN_VAPI:.vapi=.h)
PLUGIN_DEPS := $(PLUGIN_VAPI:.vapi=.deps)

$(PLUGIN_DEPS): src/plugins/mk/interfaces.mk
	@mkdir -p $(dir $@)
	rm -f $@
	$(foreach pkg,$(PLUGIN_PKG_REQS),`echo $(pkg) >> $@`)

$(PLUGIN_HEADER): $(PLUGIN_VAPI)

$(PLUGIN_VAPI): $(PLUGIN_INTERFACES) src/plugins/mk/interfaces.mk
	$(call check_valac_version)
	@mkdir -p $(dir $@)
	$(VALAC) -c $(VALAFLAGS) -X -DGETTEXT_PACKAGE='"shotbetter"' -X -I. $(foreach pkg,$(PLUGIN_PKG_REQS),--pkg=$(pkg)) --includedir=sdk --vapi=$@ --header=$(basename $@).h $(PLUGIN_INTERFACES)
	$(foreach src,$(PLUGIN_INTERFACES),`rm $(notdir $(src)).o`)
	@# valac leaves an unchanged .vapi untouched, which would keep it older
	@# than its prerequisites and force a rebuild on every later make run.
	@touch $@

