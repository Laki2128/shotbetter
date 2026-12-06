/* Copyright 2026
 *
 * The libmpv-backed player widget used by the Shotbetter video player plugin.
 *
 * mpv renders into the X11 window of a GtkDrawingArea (the same technique used
 * by Kino).  The control toolbar, seek range and property polling stay on the
 * GTK main loop; no mpv event structs cross the Vala boundary.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

private class MpvPlayer : Object, Spit.VideoPlayback.Player {
    private const uint TICK_INTERVAL_MS = 250;
    private const double MAX_VOLUME = 100.0;
    private const int DEFAULT_SPEED_INDEX = 2;

    private static double[] SPEED_VALUES = { 0.5, 0.75, 1.0, 1.25, 1.5, 2.0 };
    private static string[] SPEED_LABELS = { "0.5×", "0.75×", "1×", "1.25×", "1.5×", "2×" };

    private MpvBackend backend = new MpvBackend();

    private Gtk.VBox video_stack;
    private Gtk.EventBox video_box;
    private Gtk.DrawingArea video_area;
    private Gtk.Label status_label;
    private Gtk.Toolbar toolbar;
    private Gtk.ToolButton play_button;
    private Gtk.ToolButton mute_button;
    private Gtk.HScale seek_scale;
    private Gtk.HScale volume_scale;
    private Gtk.Label time_label;
    private Gtk.ComboBoxText speed_combo;

    private bool initialized = false;
    private bool closed = false;
    private bool updating_seek = false;
    private bool updating_volume = false;
    private bool seeking = false;
    private bool last_paused = true;
    private bool last_muted = false;
    private double duration = 0.0;
    private double last_volume = 100.0;
    private uint tick_id = 0;
    private string? pending_path = null;

    public MpvPlayer() {
        video_stack = new Gtk.VBox(false, 0);

        video_box = new Gtk.EventBox();
        Gdk.Color black = { 0, 0, 0 };
        video_box.modify_bg(Gtk.StateType.NORMAL, black);
        video_box.add_events(Gdk.EventMask.BUTTON_PRESS_MASK);

        video_area = new Gtk.DrawingArea();
        video_area.set_size_request(640, 360);
        video_area.set_double_buffered(false);
        video_box.add(video_area);
        video_area.realize.connect(on_video_realized);
        video_box.button_press_event.connect(on_video_button_press);

        status_label = new Gtk.Label(_("Video playback is unavailable."));
        status_label.set_no_show_all(true);

        video_stack.pack_start(video_box, true, true, 0);
        video_stack.pack_start(status_label, false, false, 12);

        build_toolbar();

        video_stack.show_all();
        toolbar.show_all();
        status_label.hide();
    }

    ~MpvPlayer() {
        close();
    }

    public Gtk.Widget get_widget() {
        return video_stack;
    }

    public Gtk.Toolbar get_toolbar() {
        return toolbar;
    }

    public void open(string path, string? title) {
        if (closed)
            return;

        pending_path = path;
        if (!initialized)
            return;

        backend.command("loadfile %s replace".printf(quote_arg(path)));
        backend.set_flag("pause", 0);
        pending_path = null;
    }

    public void close() {
        if (closed)
            return;

        closed = true;
        if (tick_id != 0) {
            Source.remove(tick_id);
            tick_id = 0;
        }

        backend.destroy();
        backend.unload_library();
    }

    public void play() {
        if (initialized)
            backend.set_flag("pause", 0);
    }

    public void pause() {
        if (initialized)
            backend.set_flag("pause", 1);
    }

    public void toggle_pause() {
        if (initialized)
            backend.command("cycle pause");
    }

    public void stop() {
        if (!initialized)
            return;

        backend.command("seek %f absolute+exact".printf(0.0));
        backend.set_flag("pause", 1);
        seeking = false;
        updating_seek = true;
        seek_scale.set_value(0.0);
        updating_seek = false;
        update_time_display(0.0, duration);
    }

    public void seek_relative(double seconds) {
        if (initialized)
            backend.command("seek %f relative+exact".printf(seconds));
    }

    public void adjust_volume(double delta) {
        if (!initialized)
            return;

        double value = last_volume + delta;
        if (value < 0.0)
            value = 0.0;
        if (value > MAX_VOLUME)
            value = MAX_VOLUME;
        last_volume = value;
        backend.set_double("volume", value);
        updating_volume = true;
        volume_scale.set_value(value);
        updating_volume = false;
    }

    public void toggle_mute() {
        if (!initialized)
            return;

        int muted = 0;
        backend.get_flag("mute", out muted);
        muted = (muted != 0) ? 0 : 1;
        backend.set_flag("mute", muted);
    }

    private void build_toolbar() {
        toolbar = new Gtk.Toolbar();

        play_button = new Gtk.ToolButton.from_stock(Gtk.Stock.MEDIA_PLAY);
        play_button.set_label(_("Play"));
        play_button.set_tooltip_text(_("Play/Pause"));
        play_button.clicked.connect(on_play_clicked);
        toolbar.insert(play_button, -1);

        Gtk.ToolButton stop_button = new Gtk.ToolButton.from_stock(Gtk.Stock.MEDIA_STOP);
        stop_button.set_label(_("Stop"));
        stop_button.set_tooltip_text(_("Stop"));
        stop_button.clicked.connect(on_stop_clicked);
        toolbar.insert(stop_button, -1);

        toolbar.insert(new Gtk.SeparatorToolItem(), -1);

        seek_scale = new Gtk.HScale.with_range(0.0, 1.0, 1.0);
        seek_scale.set_draw_value(false);
        seek_scale.set_can_focus(false);
        seek_scale.value_changed.connect(on_seek_changed);
        seek_scale.button_press_event.connect(on_seek_pressed);
        seek_scale.button_release_event.connect(on_seek_released);

        Gtk.ToolItem seek_item = new Gtk.ToolItem();
        seek_item.set_expand(true);
        seek_item.add(seek_scale);
        toolbar.insert(seek_item, -1);

        time_label = new Gtk.Label("0:00 / 0:00");
        time_label.set_size_request(110, -1);

        Gtk.ToolItem time_item = new Gtk.ToolItem();
        time_item.add(time_label);
        toolbar.insert(time_item, -1);

        toolbar.insert(new Gtk.SeparatorToolItem(), -1);

        mute_button = new Gtk.ToolButton(null, _("Mute"));
        mute_button.set_icon_widget(volume_icon(false));
        mute_button.set_tooltip_text(_("Mute"));
        mute_button.clicked.connect(on_mute_clicked);
        toolbar.insert(mute_button, -1);

        volume_scale = new Gtk.HScale.with_range(0.0, MAX_VOLUME, 1.0);
        volume_scale.set_draw_value(false);
        volume_scale.set_can_focus(false);
        volume_scale.set_size_request(90, -1);
        volume_scale.set_value(last_volume);
        volume_scale.value_changed.connect(on_volume_changed);

        Gtk.ToolItem volume_item = new Gtk.ToolItem();
        volume_item.add(volume_scale);
        toolbar.insert(volume_item, -1);

        toolbar.insert(new Gtk.SeparatorToolItem(), -1);

        speed_combo = new Gtk.ComboBoxText();
        for (int i = 0; i < SPEED_LABELS.length; i++)
            speed_combo.append_text(SPEED_LABELS[i]);
        speed_combo.set_active(DEFAULT_SPEED_INDEX);
        speed_combo.set_tooltip_text(_("Playback speed"));
        speed_combo.changed.connect(on_speed_changed);

        Gtk.ToolItem speed_item = new Gtk.ToolItem();
        speed_item.add(speed_combo);
        toolbar.insert(speed_item, -1);

        toolbar.realize.connect(on_toolbar_realize);
    }

    private void on_toolbar_realize(Gtk.Widget widget) {
        lock_play_button_width();
    }

    private void lock_play_button_width() {
        Gtk.Requisition play_req;
        Gtk.Requisition pause_req;

        play_button.set_label(_("Play"));
        play_button.size_request(out play_req);
        play_button.set_label(_("Pause"));
        play_button.size_request(out pause_req);

        play_button.set_size_request(
            play_req.width > pause_req.width ? play_req.width : pause_req.width, -1);
        update_play_button();
    }

    private static Gtk.Widget volume_icon(bool muted) {
        return new Gtk.Image.from_icon_name(
            muted ? "audio-volume-muted" : "audio-volume-high",
            Gtk.IconSize.LARGE_TOOLBAR);
    }

    private void update_play_button() {
        play_button.set_stock_id(last_paused ? Gtk.Stock.MEDIA_PLAY : Gtk.Stock.MEDIA_PAUSE);
        play_button.set_label(last_paused ? _("Play") : _("Pause"));
    }

    private void update_mute_button() {
        Gtk.Widget icon = volume_icon(last_muted);
        mute_button.set_icon_widget(icon);
        icon.show();
        mute_button.set_label(last_muted ? _("Unmute") : _("Mute"));
        mute_button.set_tooltip_text(last_muted ? _("Unmute") : _("Mute"));
    }

    private void on_video_realized(Gtk.Widget widget) {
        if (initialized || closed)
            return;

        Gdk.Window? window = video_area.get_window();
        if (window == null)
            return;

        ulong xid = Gdk.x11_drawable_get_xid(window);
        bool loaded = backend.load_library();
        bool created = loaded && backend.create();
        bool started = created && backend.initialize(xid.to_string());
        if (!loaded || !created || !started) {
            stderr.printf("shotbetter-mpv-player: libmpv load=%s create=%s init=%s (xid=%lu)\n",
                loaded ? "yes" : "no", created ? "yes" : "no", started ? "yes" : "no", xid);
            show_unavailable();
            return;
        }

        initialized = true;
        backend.set_double("volume", last_volume);
        int speed_index = speed_combo.get_active();
        if (speed_index >= 0 && speed_index < SPEED_VALUES.length)
            apply_speed(SPEED_VALUES[speed_index]);

        if (pending_path != null) {
            backend.command("loadfile %s replace".printf(quote_arg(pending_path)));
            backend.set_flag("pause", 0);
            pending_path = null;
        }

        tick_id = Timeout.add(TICK_INTERVAL_MS, on_tick);
    }

    private bool on_tick() {
        if (closed || !initialized) {
            tick_id = 0;
            return false;
        }

        double position = 0.0;
        double current_duration = 0.0;
        backend.get_double("time-pos", out position);
        backend.get_double("duration", out current_duration);

        if (current_duration > 0.0 && current_duration != duration) {
            duration = current_duration;
            seek_scale.set_range(0.0, duration);
        }

        if (!seeking) {
            updating_seek = true;
            seek_scale.set_value(position);
            updating_seek = false;
            update_time_display(position, duration);
        }

        int paused = 1;
        backend.get_flag("pause", out paused);
        if ((paused != 0) != last_paused) {
            last_paused = (paused != 0);
            update_play_button();
        }

        int muted = 0;
        backend.get_flag("mute", out muted);
        bool is_muted = (muted != 0);
        if (is_muted != last_muted) {
            last_muted = is_muted;
            update_mute_button();
        }

        double volume = 0.0;
        if (backend.get_double("volume", out volume)) {
            last_volume = volume;
            if (!updating_volume) {
                updating_volume = true;
                volume_scale.set_value(volume);
                updating_volume = false;
            }
        }

        return true;
    }

    private bool on_seek_pressed(Gtk.Widget widget, Gdk.EventButton event) {
        seeking = true;
        return false;
    }

    private bool on_seek_released(Gtk.Widget widget, Gdk.EventButton event) {
        if (!seeking)
            return false;

        seeking = false;
        if (initialized)
            backend.command("seek %f absolute+exact".printf(seek_scale.get_value()));

        return false;
    }

    private void on_seek_changed(Gtk.Range range) {
        if (updating_seek || seeking || !initialized)
            return;

        backend.command("seek %f absolute+exact".printf(seek_scale.get_value()));
    }

    private void on_play_clicked() {
        toggle_pause();
    }

    private void on_stop_clicked() {
        stop();
    }

    private void on_mute_clicked() {
        toggle_mute();
    }

    private void on_volume_changed(Gtk.Range range) {
        if (updating_volume || !initialized)
            return;

        last_volume = volume_scale.get_value();
        backend.set_double("volume", last_volume);
    }

    private void on_speed_changed() {
        int active = speed_combo.get_active();
        if (active < 0 || active >= SPEED_VALUES.length || !initialized)
            return;

        apply_speed(SPEED_VALUES[active]);
    }

    private void apply_speed(double speed) {
        if (initialized)
            backend.set_double("speed", speed);
    }

    private bool on_video_button_press(Gtk.Widget widget, Gdk.EventButton event) {
        if (event.button == 1) {
            toggle_pause();
            return true;
        }

        return false;
    }

    private void show_unavailable() {
        video_box.hide();
        status_label.show();
    }

    private void update_time_display(double position, double total) {
        time_label.set_text("%s / %s".printf(format_time(position), format_time(total)));
    }

    private static string format_time(double seconds) {
        int total = (seconds > 0.0) ? (int) seconds : 0;
        int hours = total / 3600;
        int minutes = (total % 3600) / 60;
        int secs = total % 60;

        if (hours > 0)
            return "%d:%02d:%02d".printf(hours, minutes, secs);

        return "%d:%02d".printf(minutes, secs);
    }

    private static string quote_arg(string value) {
        StringBuilder builder = new StringBuilder("\"");
        for (int i = 0; i < value.length; i++) {
            char c = value[i];
            if (c == '\\' || c == '"')
                builder.append_c('\\');
            builder.append_c(c);
        }
        builder.append_c('"');

        return builder.str;
    }
}
