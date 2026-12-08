#!/bin/bash
# Opens the signed app's uninstaller. All changes require confirmation in its dialog.
set -eu
release_directory="$(cd "$(dirname "$0")" && pwd)"
for app in "/Applications/Proofly.app" "$HOME/Applications/Proofly.app" "$release_directory/Proofly.app"; do
    [[ -x "$app/Contents/MacOS/Proofly" ]] || continue
    info="$app/Contents/Info.plist"
    identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info" 2>/dev/null || true)"
    version="$(/usr/libexec/PlistBuddy -c 'Print :ProoflyUninstallProtocolVersion' "$info" 2>/dev/null || true)"
    if [[ "$identifier" == com.sayedfarazi.Proofly && "$version" == 1 ]]; then
        /usr/bin/codesign --verify --deep --strict "$app"
        exec "$app/Contents/MacOS/Proofly" --uninstall
    fi
done
echo "Unzip the Proofly release and run this file from beside Proofly.app to remove remaining model downloads and settings." >&2
exit 1
