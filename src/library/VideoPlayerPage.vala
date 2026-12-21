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
        header = new Gtk.HBox(false, 10);
        header.set_border_width(12);

        title_label = new Gtk.Label(_("Video"));
        title_label.set_ellipsize(Pango.EllipsizeMode.END);
        title_label.set_alignment(0, 0.5f);
        header.pack_start(title_label, true, true, 0);

        Gtk.Button close = new Gtk.Button();
        close.set_image(new Gtk.Image.from_stock(Gtk.Stock.CLOSE, Gtk.IconSize.BUTTON));
        close.set_relief(Gtk.ReliefStyle.NONE);
        close.set_tooltip_text(_("Close"));
        close.clicked.connect(on_close_clicked);
        header.pack_end(close, false, false, 0);
        header.show_all();
    }

    public override Gtk.Toolbar get_toolbar() {
        return player.get_toolbar();
    }

    public override Gtk.Widget? get_page_header() {
        return header;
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
        if (Gdk.keyval_name(event.keyval) == "Escape") {
            LibraryWindow.get_app().close_video_page(this);
            return true;
        }

        return base.on_app_key_pressed(event);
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
            "<Ctrl>W", TRANSLATABLE, on_close };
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

        Gtk.ActionEntry file = { "FileMenu", null, TRANSLATABLE, null, null, null };
        file.label = _("_File");
        actions += file;

        Gtk.ActionEntry video = { "VideoMenu", null, TRANSLATABLE, null, null, null };
        video.label = _("_Video");
        actions += video;

        Gtk.ActionEntry view = { "ViewMenu", null, TRANSLATABLE, null, null, null };
        view.label = _("_View");
        actions += view;

        Gtk.ActionEntry help = { "HelpMenu", null, TRANSLATABLE, null, null, null };
        help.label = _("_Help");
        actions += help;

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
