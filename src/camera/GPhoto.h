#ifndef SHOTBETTER_GPHOTO_SHIM_H
#define SHOTBETTER_GPHOTO_SHIM_H

#include <gphoto2/gphoto2-port-info-list.h>
#include <gphoto2/gphoto2-result.h>

static inline const char *shotbetter_port_info_path (GPPortInfo info) {
    char *path = NULL;
    if (gp_port_info_get_path (info, &path) != GP_OK)
        return NULL;
    return path;
}

#endif
