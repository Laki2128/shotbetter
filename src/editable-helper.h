/* SPDX-License-Identifier: GPL-3.0-or-later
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

#ifndef SHOTBETTER_EDITABLE_HELPER_H
#define SHOTBETTER_EDITABLE_HELPER_H

#include <gtk/gtk.h>

static inline void shotbetter_editable_insert_text (GtkEditable *editable, const gchar *text,
    gint length, gint *position) {
    gtk_editable_insert_text (editable, text, length, position);
}

#endif
