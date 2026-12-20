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


# List of all units in the system.  Use directory name rather than namespace.
#
# This list is primarily used at compile time to build the executable.
#
# NOTE: The unit-unit must be first.  Units may follow in any order thereafter.
#
# NOTE: Be sure to add the unit to the appropriate APP_UNITS .mk file.
UNITS = \
	unit \
	util \
	threads \
	db \
	plugins \
	analysis \
	contentsearch \
	slideshow \
	photos \
	library \
	direct \
	core \
	people \
	sidebar \
	events \
	tags \
	albums \
	camera \
	searches

# Name(s) of units that represent application entry points.  These units will have init and
# termination entry points generated: Name.unitize_init() and Name.unitize_terminate().  These
# methods should be called in main().  They will initialize the named unit and all is prerequisite
# units, thereby initializing the entire application.
APP_UNITS = Library Direct
