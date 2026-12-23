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

/**
 * The in-window video playback extension point.
 *
 * A provider owns the playback engine and returns a self-contained GTK widget
 * with its own controls.  The host supplies the video path and embeds the
 * widget in a normal Page.  Keeping playback behind an extension point means
 * the library does not depend on any particular media framework, and builds
 * without libmpv or another engine still work.
 */
namespace Spit.VideoPlayback {

public const int CURRENT_INTERFACE = 0;

/**
 * One live player instance.  The host owns the returned widget and must call
 * {@link close} when the page is destroyed.
 *
 * All methods are called on the GTK main thread.
 */
public interface Player : Object {
    /**
     * Returns the widget the host should insert into its player page.
     */
    public abstract Gtk.Widget get_widget();

    /**
     * Returns the control toolbar the host should use as the page's bottom
     * toolbar.  Keeping the controls in the normal page toolbar gives the
     * player the same size and theme style as the other library pages.
     */
    public abstract Gtk.Toolbar get_toolbar();

    /**
     * Starts playing a local file.  Any previous media is replaced.  The title
     * is for display only and may be null.
     */
    public abstract void open(string path, string? title);

    /**
     * Stops playback and releases the engine.  The object is not reused after
     * this call.
     */
    public abstract void close();

    public abstract void play();
    public abstract void pause();
    public abstract void toggle_pause();
    public abstract void stop();

    /**
     * Seeks relative to the current position.  Negative values seek backwards.
     */
    public abstract void seek_relative(double seconds);

    /**
     * Adjusts the volume by the supplied amount.  The provider clamps it.
     */
    public abstract void adjust_volume(double delta);

    public abstract void toggle_mute();
}

/**
 * Optional page-level requests a player can make when it implements this
 * interface.  The host decides how they affect the containing page, so a
 * provider never needs to know about LibraryWindow or the library UI.
 */
public interface PlayerInteraction : Object {
    /** The user asked to toggle fullscreen (for example by double-clicking). */
    public signal void fullscreen_requested();

    /** The player cannot continue and its error panel offers Close. */
    public signal void close_requested();

    /** Gives keyboard focus to the playback surface, not the controls. */
    public abstract void focus_media();
}

/**
 * A provider of in-window video playback.
 */
public interface Descriptor : Object, Spit.Pluggable {
    /**
     * Returns false when the playback engine or another runtime requirement is
     * missing.  The host then falls back to the system default video player.
     */
    public abstract bool is_available();

    /**
     * Creates a player.  The host supplies the usual config/cancellation host
     * interface.  A provider may return null if playback cannot be started.
     */
    public abstract Player? create_player(Spit.HostInterface host);

    //
    // For future expansion.
    //
    protected virtual void reserved0() {}
    protected virtual void reserved1() {}
    protected virtual void reserved2() {}
    protected virtual void reserved3() {}
    protected virtual void reserved4() {}
    protected virtual void reserved5() {}
    protected virtual void reserved6() {}
    protected virtual void reserved7() {}
}

}
