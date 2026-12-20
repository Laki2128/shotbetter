dnl SPDX-License-Identifier: GPL-3.0-or-later
dnl This program is free software: you can redistribute it and/or modify
dnl it under the terms of the GNU General Public License as published by
dnl the Free Software Foundation, either version 3 of the License, or
dnl (at your option) any later version.
dnl
dnl This program is distributed in the hope that it will be useful,
dnl but WITHOUT ANY WARRANTY; without even the implied warranty of
dnl MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
dnl GNU General Public License for more details.
dnl
dnl You should have received a copy of the GNU General Public License
dnl along with this program.  If not, see <https://www.gnu.org/licenses/>.
dnl
prefix=_PREFIX_
exec_prefix=${prefix}
libdir=${exec_prefix}/_LIB_
datarootdir=${prefix}/share
includedir=${prefix}/include
vapidir=${datarootdir}/vala/vapi

Name: Shotbetter Plugin Development
Description: Headers and Vala API for building Shotbetter plugins
Requires: _REQUIREMENTS_
Version: _VERSION_
Cflags: -I${includedir}/shotbetter
