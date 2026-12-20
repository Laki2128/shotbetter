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

# unitize.mk
#
# Post-processes each unit's .mk file to properly add its requirements to the master Makefile.

# append files to SRC_FILES (*don't* use +=, that's a recursive append)
UNITIZED_SRC_FILES := $(UNITIZED_SRC_FILES) src/$(UNIT_DIR)/$(UNIT_NAME).vala $(foreach file,$(UNIT_FILES),src/$(UNIT_DIR)/$(file))

# append unit namespace to master list
UNIT_NAMESPACES := $(UNIT_NAMESPACES) $(UNIT_NAME)

# append unit resources to master list
UNIT_RESOURCES := $(UNIT_RESOURCES) $(foreach rc,$(UNIT_RC),src/$(UNIT_DIR)/$(rc))

# create custom uses lists for this unit; note that the unit-unit is automatically included
# (unless the unit is the unit-unit)
ifneq ($(UNIT_NAME),Unit)
$(UNIT_NAME)_USES := Unit $(UNIT_USES)
else
$(UNIT_NAME)_USES := $(UNIT_USES)
endif
$(UNIT_NAME)_USES_INITS := $(foreach uses,$($(UNIT_NAME)_USES),$(uses).init_entry();)
$(UNIT_NAME)_USES_TERMINATORS := $(foreach uses,$($(UNIT_NAME)_USES),$(uses).terminate_entry();)

# clear unit variables so they are not appended to by the next unit
UNIT_NAME=
UNIT_DIR=
UNIT_FILES=
UNIT_USES=
UNIT_RC=
