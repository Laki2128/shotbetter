/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2010-2011 Yorba Foundation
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
namespace GLib {
    [Compact]
    [CCode (cheader_filename = "locale.h", cname = "struct lconv")]
    public class LConv {
      public string decimal_point;
      public string thousands_sep;
      public string grouping;

      public string int_curr_symbol;
      public string currency_symbol;
      public string mon_decimal_point;
      public string mon_thousands_sep;
      public string mon_grouping;
      public string positive_sign;
      public string negative_sign;
      public char int_frac_digits;
      public char frac_digits;

      public char p_cs_precedes;
      public char p_sep_by_space;
      public char n_cs_precedes;
      public char n_sep_by_space;

      public char p_sign_posn;
      public char n_sign_posn;

      public char int_p_cs_precedes;
      public char int_p_sep_by_space;
      public char int_n_cs_precedes;
      public char int_n_sep_by_space;
      public char int_p_sign_posn;
      public char int_n_sign_posn;
    }
	
    namespace Intl {
        [CCode (cname = "localeconv", cheader_filename = "locale.h")]
        public static unowned LConv localeconv();
    }
}

