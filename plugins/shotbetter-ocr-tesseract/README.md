# OCR (Tesseract)

Optional local OCR for Shotbetter.  The plugin runs the system `tesseract`
executable out of process, so a missing or crashed engine cannot take the
application down.  It never uploads images or text.

## Requirements

- `tesseract` 4 or newer on `PATH`, or in `SHOTBETTER_TESSERACT`.
- The language data for the language selected in the plugin settings.  The
  Debian package `tesseract-ocr-eng` provides `eng`; install other
  `tesseract-ocr-<lang>` packages for more languages.

Tesseract is optional at build time.  The Vala application and this plugin
build without it; the plugin simply reports itself unavailable.

## Installation and settings

1. Install Tesseract and at least one language pack.
2. Open **Edit → Preferences → Plugins** and enable **OCR (Tesseract)**.
3. Select the plugin and use **Settings** to choose the language, toggle
   automatic analysis of imported photos, or press **Recheck** after
   installing language data.

Only one OCR engine can be enabled.  Enabling this plugin disables the other
OCR engine and vice versa.

## Manual verification

Use a throwaway library.  Never point these commands at a real library.

```sh
# Generate a text image.
convert -size 1200x400 xc:white -fill black -font DejaVu-Sans \
    -pointsize 72 -gravity center \
    -annotate +0+0 "Hello Shotbetter OCR 2026" /tmp/ocr-sample.png

# Run Shotbetter against a temporary catalogue and config directory.
mkdir -p /tmp/ocr-config/shotbetter
HOME=/home/laki XDG_CONFIG_HOME=/tmp/ocr-config \
    LD_LIBRARY_PATH=../shotbetter-buildenv/sysroot/lib \
    ./shotbetter --datadir=/tmp/ocr-data
```

Then:

1. Import `/tmp/ocr-sample.png`.
2. Enable **OCR (Tesseract)** in **Preferences → Plugins** if it is not already
   enabled.
3. The photo is queued automatically while `auto_import` is on; a forced scan
   can be started with **Photos → Recognize Text** (available with the OCR
   host controls).
4. Search for `Hello Shotbetter` once the search scopes are present.
5. Open the photo and copy the recognized line from the Text panel.

The recognition pipeline itself can be checked independently with the pure
parser tests:

```sh
./build.sh test
```

`tests/ocr-test.vala` covers grouping, CRLF, empty rows, malformed columns and
missing confidence.

## Engine key

The scan ledger key is `tesseract-<version>|<language>|prep2`.  Changing the
Tesseract version, the selected language or the preprocessing revision causes
photos to be scanned again.  Old engine rows are left in place until they are
rescanned or explicitly deleted by the host.
