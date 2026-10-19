#ifndef SHOTBETTER_EDITABLE_HELPER_H
#define SHOTBETTER_EDITABLE_HELPER_H

#include <gtk/gtk.h>

static inline void shotbetter_editable_insert_text (GtkEditable *editable, const gchar *text,
    gint length, gint *position) {
    gtk_editable_insert_text (editable, text, length, position);
}

#endif
