#!/bin/bash
# Builds Midokoro and installs it in ~/Applications. Run it again to update.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcode-select -p >/dev/null 2>&1; then
    echo "Install the Command Line Tools first: xcode-select --install" >&2
    exit 1
fi

swift build -c release --product Midokoro
built="$(swift build -c release --show-bin-path)/Midokoro"

# The installed app is replaced only after the build succeeds.
new=".build/Midokoro.app"
rm -rf "$new"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources"
cp "$built" "$new/Contents/MacOS/"
cp App/Info.plist "$new/Contents/"
cp App/AppIcon.icns "$new/Contents/Resources/"
codesign --force --sign - --entitlements App/Midokoro.entitlements "$new"

app="$HOME/Applications/Midokoro.app"
if pgrep -xq Midokoro; then
    echo "Midokoro is running. Quit it, then run this again." >&2
    exit 1
fi
mkdir -p "$HOME/Applications"
rm -rf "$app"
mv "$new" "$app"

echo "Midokoro is installed. Open it from Spotlight."
