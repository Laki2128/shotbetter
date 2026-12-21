# SPDX-License-Identifier: GPL-3.0-or-later
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.


# UNIT_NAME is the Vala namespace.  A file named UNIT_NAME.vala must be in this directory with
# a init() and terminate() function declared in the namespace.
UNIT_NAME := Db

# UNIT_DIR should match the subdirectory the files are located in.  Generally UNIT_NAME in all
# lowercase.  The name of this file should be UNIT_DIR.mk.
UNIT_DIR := db

# All Vala files in the unit should be listed here with no subdirectory prefix.
#
# NOTE: Do *not* include the unit's master file, i.e. UNIT_NAME.vala.
UNIT_FILES := \
    DatabaseTable.vala \
    KeyedPhotoLedgerTable.vala \
    SchemaUpgrade.vala \
    TransactionManager.vala \
    WalCheckpoint.vala \
    PhotoTable.vala \
    FaceDetectionTable.vala \
    FaceScanTable.vala \
    FaceConstraintTable.vala \
    PhotoEmbeddingTable.vala \
    CategoryLabelTable.vala \
    LabelScanTable.vala \
    OcrLineTable.vala \
    OcrScanTable.vala \
    SearchRejectionTable.vala \
    FaceTable.vala \
    PersonTable.vala \
    EventTable.vala \
    TagTable.vala \
    AlbumTable.vala \
    TombstoneTable.vala \
    VideoTable.vala \
    VersionTable.vala \
    SavedSearchDBTable.vala

# Any unit this unit relies upon (and should be initialized before it's initialized) should
# be listed here using its Vala namespace.
#
# NOTE: All units are assumed to rely upon the unit-unit.  Do not include that here.
UNIT_USES :=

# List any additional files that are used in the build process as a part of this unit that should
# be packaged in the tarball.  File names should be relative to the unit's home directory.
UNIT_RC :=

# unitize.mk must be called at the end of each UNIT_DIR.mk file.
include unitize.mk

