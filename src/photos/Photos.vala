/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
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

/* This file is the master unit file for the Photo unit.  It should be edited to include
 * whatever code is deemed necessary.
 *
 * The init() and terminate() methods are mandatory.
 *
 * If the unit needs to be configured prior to initialization, add the proper parameters to
 * the preconfigure() method, implement it, and ensure in init() that it's been called.
 */

namespace Photos {

// preconfigure may be deleted if not used.
public void preconfigure() {
}

public void warm_up_types() {
    Application.ensure_type(typeof(PhotoImportParams));
    Application.ensure_type(typeof(PhotoFileInterrogator));
    Application.ensure_type(typeof(DetectedPhotoInformation));
    Application.ensure_type(typeof(PhotoFileSniffer));
    Application.ensure_type(typeof(PhotoFileFormatDriver));
    Application.ensure_type(typeof(PhotoFileFormatProperties));
    Application.ensure_type(typeof(PhotoFileAdapter));
    Application.ensure_type(typeof(PhotoPreview));
    Application.ensure_type(typeof(PhotoMetadata));
    Application.ensure_type(typeof(MediaMetadata));
    Application.ensure_type(typeof(MetadataDateTime));
}

public void init() throws Error {
}

public void terminate() {
}

}

