#!/usr/bin/env bash
# Builds Winnow.app into ./build, ad-hoc signed so it runs without a developer certificate.
#
#   VERSION=1.2.0   sets the version shown in Finder and About (default: the one in Resources/Info.plist)
#   UNIVERSAL=1     builds for Apple Silicon and Intel in one app (used for releases)
#   RELEASE=1       refuses to build without SUPublicEDKey in Resources/Info.plist: an app released
#                   without the update key can never install an update
set -euo pipefail

cd "$(dirname "$0")"

info="Resources/Info.plist"

# The public half of the Sparkle update key. A build for this Mac works without it (the updater
# stays off); a release must have it.
if ! plutil -extract SUPublicEDKey raw "$info" >/dev/null 2>&1; then
    if [ "${RELEASE:-0}" = "1" ]; then
        echo "build-app: $info has no SUPublicEDKey. A release build needs the public Sparkle key;" >&2
        echo "build-app: see \"Update signing key\" in README.md." >&2
        exit 1
    fi
    echo "build-app: warning: $info has no SUPublicEDKey, so this build cannot update itself" >&2
fi

arch_flags=()
if [ "${UNIVERSAL:-0}" = "1" ]; then
    arch_flags=(--arch arm64 --arch x86_64)
fi

swift build -c release --product Winnow ${arch_flags[@]+"${arch_flags[@]}"}
bin_path="$(swift build -c release --product Winnow ${arch_flags[@]+"${arch_flags[@]}"} --show-bin-path)"
binary="$bin_path/Winnow"

app="build/Winnow.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$binary" "$app/Contents/MacOS/Winnow"
# Sparkle (the updater) ships as a framework; ditto keeps its symlinks intact.
ditto "$bin_path/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
# The app finds the framework through this search path. Package.swift may already set it, and
# adding it twice is an error.
load_commands="$(otool -l "$app/Contents/MacOS/Winnow")"
if ! grep -q "path @executable_path/../Frameworks " <<<"$load_commands"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/Winnow"
fi
# Resource bundles SwiftPM made for the targets (translations and other resources), if any.
for bundle in "$bin_path"/*.bundle; do
    [ -d "$bundle" ] || continue
    ditto "$bundle" "$app/Contents/Resources/$(basename "$bundle")"
done
cp "$info" "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

if [ -n "${VERSION:-}" ]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$VERSION" "$app/Contents/Info.plist"
fi
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"

# Sign what is nested before the app: signing the app seals everything inside it. Sparkle's
# helpers go innermost first, as its documentation describes for signing it by hand.
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign --force --sign - "$sparkle/XPCServices/Installer.xpc"
codesign --force --sign - --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
codesign --force --sign - "$sparkle/Autoupdate"
codesign --force --sign - "$sparkle/Updater.app"
codesign --force --sign - "$app/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "Built $app ($version)"
