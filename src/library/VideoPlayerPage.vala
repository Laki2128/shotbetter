/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

namespace Library {

/**
 * A transient page that hosts a video player supplied through the
 * Spit.VideoPlayback extension point.  The plugin owns the playback engine and
 * its control bar; this page only supplies the window, title header and menu
 * commands.
 */
public class VideoPlayerPage : Page {
    private Spit.VideoPlayback.Player player;
    private Gtk.HBox header;
    private Gtk.Label title_label;

    public VideoPlayerPage(Spit.VideoPlayback.Player player) {
        base (_("Video"));

        this.player = player;

        set_border_width(0);
        set_shadow_type(Gtk.ShadowType.NONE);
        set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.NEVER);

        build_header();

        Gtk.Widget widget = player.get_widget();
        widget.show_all();
        add_with_viewport(widget);
    }

    ~VideoPlayerPage() {
    }

    private void build_header() {
        Gtk.Button fullscreen = new Gtk.Button();
        fullscreen.set_image(new Gtk.Image.from_stock(Gtk.Stock.FULLSCREEN,
            Gtk.IconSize.BUTTON));
        fullscreen.set_relief(Gtk.ReliefStyle.NONE);
        fullscreen.set_tooltip_text(_("Fullscreen (F11)"));
        fullscreen.clicked.connect(on_fullscreen_clicked);

        Gtk.Button close;
        header = build_close_header(_("Video"), out title_label, out close, fullscreen);
        close.clicked.connect(on_close_clicked);
    }

    public override Gtk.Toolbar get_toolbar() {
        return player.get_toolbar();
    }

    public override Gtk.Widget? get_page_header() {
        return header;
    }

    public override bool keeps_toolbar_in_fullscreen() {
        return true;
    }

    public void open_video(Video video) {
        string title = video.get_title();
        if (is_string_empty(title)) {
            string filename = video.get_filename();
            File file = File.new_for_path(filename);
            title = file.get_basename();
        }

        open_path(video.get_file().get_path(), title);
    }

    public void open_path(string path, string? title) {
        string display_title = title;
        if (display_title == null || is_string_empty(display_title))
            display_title = File.new_for_path(path).get_basename();

        set_page_name(_("Video: %s").printf(display_title));
        title_label.set_text(display_title);
        player.open(path, display_title);
    }

    public override void switched_to() {
        base.switched_to();

        Spit.VideoPlayback.PlayerInteraction? interaction =
            player as Spit.VideoPlayback.PlayerInteraction;
        if (interaction != null)
            interaction.focus_media();
    }

    public override void switching_from() {
        // Do not keep playing audio for a page the user has left.
        player.pause();
        base.switching_from();
    }

    public override void destroy() {
        player.close();
        base.destroy();
    }

    protected override bool on_app_key_pressed(Gdk.EventKey event) {
        string key = Gdk.keyval_name(event.keyval);
        if (key == "Escape") {
            LibraryWindow window = LibraryWindow.get_app();
            if (window.is_browser_fullscreen())
                window.set_browser_fullscreen(false);
            else
                window.close_video_page(this);

            return true;
        }

        // Handle transport keys before GTK's default arrow-key focus
        // navigation.  Focused sliders and menus see the event first, so
        // their normal arrow and Space behaviour is preserved.
        bool has_command_modifier = (event.state
            & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.MOD1_MASK)) != 0;
        if (!has_command_modifier) {
            bool shift = (event.state & Gdk.ModifierType.SHIFT_MASK) != 0;

            switch (key) {
                case "space":
                case "k":
                case "K":
                    player.toggle_pause();
                    return true;

                case "s":
                case "S":
                    player.stop();
                    return true;

                case "Left":
                    player.seek_relative(shift ? -30.0 : -10.0);
                    return true;

                case "Right":
                    player.seek_relative(shift ? 30.0 : 10.0);
                    return true;

                case "Up":
                    player.adjust_volume(5.0);
                    return true;

                case "Down":
                    player.adjust_volume(-5.0);
                    return true;

                case "m":
                case "M":
                    player.toggle_mute();
                    return true;

                case "f":
                case "F":
                case "F11":
                    toggle_fullscreen();
                    return true;

                case "Return":
                case "KP_Enter":
                    if (focus_is_in_player()) {
                        toggle_fullscreen();
                        return true;
                    }
                    break;
            }
        }

        return base.on_app_key_pressed(event);
    }

    private bool focus_is_in_player() {
        Gtk.Window? window = get_toplevel() as Gtk.Window;
        Gtk.Widget? focus = window != null ? window.get_focus() : null;
        if (focus == null)
            return true;

        Gtk.Widget widget = player.get_widget();
        return focus == widget || focus.is_ancestor(widget);
    }

    private void toggle_fullscreen() {
        LibraryWindow window = LibraryWindow.get_app();
        window.set_browser_fullscreen(!window.is_browser_fullscreen());
    }

    private void on_fullscreen_clicked() {
        toggle_fullscreen();
    }

    private void on_close_clicked() {
        LibraryWindow.get_app().close_video_page(this);
    }

    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        base.init_collect_ui_filenames(ui_filenames);

        ui_filenames.add("video_player.ui");
    }

    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();

        Gtk.ActionEntry close = { "CloseVideoPlayer", Gtk.Stock.CLOSE, TRANSLATABLE,
            null, TRANSLATABLE, on_close };
        close.label = _("_Close Video");
        actions += close;

        Gtk.ActionEntry play_pause = { "VideoPlayPause", Gtk.Stock.MEDIA_PLAY,
            TRANSLATABLE, "space", TRANSLATABLE, on_play_pause };
        play_pause.label = _("_Play/Pause");
        actions += play_pause;

        Gtk.ActionEntry stop = { "VideoStop", Gtk.Stock.MEDIA_STOP, TRANSLATABLE,
            "s", TRANSLATABLE, on_stop };
        stop.label = _("_Stop");
        actions += stop;

        Gtk.ActionEntry seek_back = { "VideoSeekBack", Gtk.Stock.MEDIA_REWIND,
            TRANSLATABLE, "Left", TRANSLATABLE, on_seek_back };
        seek_back.label = _("Seek _Backward");
        actions += seek_back;

        Gtk.ActionEntry seek_forward = { "VideoSeekForward", Gtk.Stock.MEDIA_FORWARD,
            TRANSLATABLE, "Right", TRANSLATABLE, on_seek_forward };
        seek_forward.label = _("Seek _Forward");
        actions += seek_forward;

        Gtk.ActionEntry volume_up = { "VideoVolumeUp", null, TRANSLATABLE, "Up",
            TRANSLATABLE, on_volume_up };
        volume_up.label = _("Volume _Up");
        actions += volume_up;

        Gtk.ActionEntry volume_down = { "VideoVolumeDown", null, TRANSLATABLE, "Down",
            TRANSLATABLE, on_volume_down };
        volume_down.label = _("Volume _Down");
        actions += volume_down;

        Gtk.ActionEntry mute = { "VideoMute", null, TRANSLATABLE, "m", TRANSLATABLE,
            on_mute };
        mute.label = _("_Mute");
        actions += mute;

        actions = add_standard_menu_actions(actions, false, false);

        Gtk.ActionEntry video = { "VideoMenu", null, TRANSLATABLE, null, null, null };
        video.label = _("_Video");
        actions += video;

        return actions;
    }

    private void on_close(Gtk.Action action) {
        LibraryWindow.get_app().close_video_page(this);
    }

    private void on_play_pause(Gtk.Action action) {
        player.toggle_pause();
    }

    private void on_stop(Gtk.Action action) {
        player.stop();
    }

    private void on_seek_back(Gtk.Action action) {
        player.seek_relative(-10.0);
    }

    private void on_seek_forward(Gtk.Action action) {
        player.seek_relative(10.0);
    }

    private void on_volume_up(Gtk.Action action) {
        player.adjust_volume(5.0);
    }

    private void on_volume_down(Gtk.Action action) {
        player.adjust_volume(-5.0);
    }

    private void on_mute(Gtk.Action action) {
        player.toggle_mute();
    }
}

}
