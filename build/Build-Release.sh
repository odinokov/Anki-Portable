#!/bin/sh
# Builds the release zip from the tracked files of HEAD and checks it.
# .gitattributes (export-ignore, eol) decides what goes in.
# Usage: sh build/Build-Release.sh [out.zip]
set -eu
cd "$(dirname "$0")/.."
out=${1:-Anki-Portable.zip}

git archive --format=zip --prefix=Anki-Portable/ -o "$out" HEAD

fail() { echo "release zip: $1" >&2; exit 1; }
names=$(unzip -Z1 "$out")
required='AnkiPortable.exe Install-Update.bat LICENSE App/Utils/Update-Anki.ps1 App/AppInfo/appinfo.ini App/AppInfo/Launcher/AnkiPortable.ini App/Setup/anki_portable_setup/__init__.py Other/Source/PortableApps.comLauncher-GPL.txt Other/Source/PortableApps.comLauncher-source.txt'
if git cat-file -e HEAD:README.md 2>/dev/null; then required="$required README.md"; fi
for file in $required; do
    echo "$names" | grep -qxF "Anki-Portable/$file" || fail "missing $file"
done
if echo "$names" | grep -v '^Anki-Portable/'; then fail 'entry outside Anki-Portable/'; fi
# Unzipping over an old folder must not touch user data or the downloaded app.
if echo "$names" | grep -iE '^Anki-Portable/(Data|App/Anki(\.new|\.old)?|\.agent-out|\.claude|\.github|tests|HANDOFF\.md)(/|$)'; then
    fail 'forbidden entry'
fi
unzip -p "$out" Anki-Portable/Install-Update.bat |
    awk '!/\r$/ { bad = 1 } END { exit bad || !NR }' || fail 'Install-Update.bat is not CRLF'
echo "release zip ok: $out"
