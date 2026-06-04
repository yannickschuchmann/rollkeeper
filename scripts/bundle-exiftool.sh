#!/bin/bash
# bundle-exiftool.sh
#
# Copies the exiftool Perl script + its required modules into a destination
# directory in the layout Rollkeeper expects:
#
#   <dst>/exiftool                 # the Perl script
#   <dst>/lib/Image/ExifTool/...   # ExifTool modules
#   <dst>/lib/Image/ExifTool.pm
#   <dst>/lib/File/RandomAccess.pm # required by ExifTool.pm
#
# Invoked at runtime via:  /usr/bin/perl <dst>/exiftool <args...>
#
# Usage:
#   scripts/bundle-exiftool.sh [DEST_DIR] [EXIFTOOL_LIBEXEC]
#
# Defaults:
#   DEST_DIR          = Rollkeeper/Resources/exiftool (relative to repo root)
#   EXIFTOOL_LIBEXEC  = the Homebrew exiftool libexec (auto-detected)
#
# This is also suitable as an Xcode "Run Script" build phase to refresh the
# bundled copy from the installed exiftool.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${1:-$REPO_ROOT/Rollkeeper/Resources/exiftool}"

# Locate the exiftool libexec (script + perl5 modules).
if [ -n "${2:-}" ]; then
  LIBEXEC="$2"
else
  # Resolve via brew if available, else fall back to a glob.
  if command -v brew >/dev/null 2>&1; then
    CELLAR="$(brew --prefix)/Cellar/exiftool"
  else
    CELLAR="/usr/local/Cellar/exiftool"
  fi
  # newest installed version
  LIBEXEC="$(ls -d "$CELLAR"/*/libexec 2>/dev/null | sort -V | tail -1)"
fi

if [ -z "${LIBEXEC:-}" ] || [ ! -f "$LIBEXEC/bin/exiftool" ]; then
  echo "error: could not find exiftool libexec (looked at: ${LIBEXEC:-<none>})" >&2
  echo "       install with 'brew install exiftool' or pass the libexec path as arg 2." >&2
  exit 1
fi

SRC="$LIBEXEC/lib/perl5"
echo "Bundling exiftool from: $LIBEXEC"
echo "                    to: $DEST"

rm -rf "$DEST"
mkdir -p "$DEST/lib/Image" "$DEST/lib/File"

cp "$LIBEXEC/bin/exiftool" "$DEST/exiftool"
chmod +x "$DEST/exiftool"
cp -R "$SRC/Image/ExifTool" "$DEST/lib/Image/"
cp "$SRC/Image/ExifTool.pm" "$DEST/lib/Image/"
cp "$SRC/Image/ExifTool.pod" "$DEST/lib/Image/" 2>/dev/null || true
cp "$SRC/File/RandomAccess.pm" "$DEST/lib/File/"
cp "$SRC/File/RandomAccess.pod" "$DEST/lib/File/" 2>/dev/null || true

# License + version pin.
README="$(dirname "$LIBEXEC")/README"
[ -f "$README" ] && cp "$README" "$DEST/README.txt"
/usr/bin/perl "$DEST/exiftool" -ver > "$DEST/VERSION.txt"

echo "Bundled exiftool $(cat "$DEST/VERSION.txt"). Verifying..."
/usr/bin/perl "$DEST/exiftool" -ver >/dev/null && echo "OK"
