#!/bin/sh
# Build Live Translate.app (this Mac's architecture) into dist/.
#
#   build/make-app.sh [--notarize]
#
# For use on this Mac, the app is signed with an Apple Development identity:
# DEV_IDENTITY if set, else the first "Apple Development" one in the keychain,
# else ad-hoc. A certificate keeps the app the same app across builds, so the
# Keychain (the Hugging Face token) and the microphone permission don't ask
# again after each one; ad-hoc, every build is new to them. With --notarize it is signed
# with a Developer ID, sent to Apple for notarization, and has the ticket
# stapled to it. That needs APPLE_IDENTITY, and for notarytool either
# NOTARY_PROFILE (a keychain profile, on your Mac) or an App Store Connect API
# key: NOTARY_KEY (the .p8 file), NOTARY_KEY_ID and NOTARY_ISSUER_ID (as the
# GitHub release workflow does). Each comes from the environment or signing.env
# beside this script (see signing.env.example). VERSION, if set, is the app's
# version (CFBundleShortVersionString and CFBundleVersion).
#
# The app sets its engines up itself, on a Mac with nothing installed: it
# carries uv (Contents/Helpers/uv), which downloads a standalone Python and
# each engine's packages into the folder chosen in Settings, and the Python
# workers (Contents/Resources/python). uv is taken from UV, else the PATH, else
# ~/.local/bin/uv, and must be arm64 (MLX needs Apple silicon).
#
# --notarize also leaves dist/LiveTranslate.zip, for a GitHub release.
set -e
here=$(cd "$(dirname "$0")" && pwd)   # build
pkg=$(dirname "$here")                # package root

notarize=
for arg; do
    case "$arg" in
        --notarize) notarize=1 ;;
        *) echo "usage: $0 [--notarize]" >&2; exit 2 ;;
    esac
done

# setting NAME: from the environment, else its line in signing.env. The file is
# not run as shell, so a value with spaces needs no quotes.
setting() {
    eval "value=\${$1:-}"
    if [ -z "$value" ] && [ -f "$here/signing.env" ]; then
        value=$(sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$here/signing.env" |
            tail -1 | sed 's/[[:space:]]*$//; s/^"\(.*\)"$/\1/')
    fi
    printf '%s' "$value"
}
identity=$(setting APPLE_IDENTITY)
dev_identity=$(setting DEV_IDENTITY)
if [ -z "$dev_identity" ]; then
    dev_identity=$(security find-identity -v -p codesigning 2>/dev/null |
        sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "Apple Development: .*/\1/p' | head -1)
fi
profile=$(setting NOTARY_PROFILE)
key=$(setting NOTARY_KEY)
key_id=$(setting NOTARY_KEY_ID)
issuer=$(setting NOTARY_ISSUER_ID)
if [ -n "$notarize" ] && { [ -z "$identity" ] ||
    { [ -z "$profile" ] && { [ -z "$key" ] || [ -z "$key_id" ] || [ -z "$issuer" ]; }; }; }; then
    echo "ERROR: --notarize needs APPLE_IDENTITY, and NOTARY_PROFILE or NOTARY_KEY," \
        "NOTARY_KEY_ID and NOTARY_ISSUER_ID (environment or $here/signing.env)" >&2
    exit 1
fi
# notary COMMAND ...: notarytool, signed in with the API key if there is one.
notary() {
    if [ -n "$key" ]; then
        xcrun notarytool "$@" --key "$key" --key-id "$key_id" --issuer "$issuer"
    else
        xcrun notarytool "$@" --keychain-profile "$profile"
    fi
}

# SwiftPM stamps the minimum version as the SDK too, and macOS then gives the
# app its old look, without Liquid Glass. Say which SDK it really is.
sdk=$(xcrun --sdk macosx --show-sdk-version)
swift_build() {
    swift build --package-path "$pkg" -c release \
        -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk" "$@"
}
swift_build
bin=$(swift_build --show-bin-path)

out="$pkg/dist"
app="$out/Live Translate.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/LiveTranslate" "$app/Contents/MacOS/LiveTranslate"
strip "$app/Contents/MacOS/LiveTranslate"
cp "$here/Info.plist" "$app/Contents/"
if [ -n "${VERSION:-}" ]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$VERSION" "$app/Contents/Info.plist"
fi
# The commit it's built from: the in-app updater tells a release's very build
# from another made from a tag that was moved.
if commit=$(git -C "$pkg" rev-parse HEAD 2>/dev/null); then
    plutil -replace LTCommit -string "$commit" "$app/Contents/Info.plist"
fi
cp "$here/AppIcon.icns" "$pkg/LICENSE.md" "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/python/engines" "$app/Contents/Helpers"
cp "$pkg/python/worker.py" "$app/Contents/Resources/python/"
cp "$pkg"/python/engines/*.py "$app/Contents/Resources/python/engines/"
cp -R "$pkg/python/voices" "$app/Contents/Resources/python/"
uv=${UV:-$(command -v uv || echo "$HOME/.local/bin/uv")}
if [ ! -x "$uv" ]; then
    echo "ERROR: no uv to put in the app (set UV=/path/to/uv)" >&2
    exit 1
fi
cp "$uv" "$app/Contents/Helpers/uv"
xattr -cr "$app"

if [ -z "$notarize" ]; then
    sign=${dev_identity:--}
    codesign --force --timestamp=none -s "$sign" "$app/Contents/Helpers/uv"
    codesign --force --timestamp=none -s "$sign" "$app"
    codesign --verify --deep --strict "$app"
    if [ "$sign" = "-" ]; then
        echo "built $app (ad-hoc signed: no Apple Development identity)"
    else
        echo "built $app (signed for development)"
    fi
    exit 0
fi
codesign --force --options runtime --timestamp --sign "$identity" "$app/Contents/Helpers/uv"
codesign --force --options runtime --timestamp --sign "$identity" \
    --entitlements "$here/LiveTranslate.entitlements" "$app"
codesign --verify --deep --strict "$app"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ditto -c -k --keepParent "$app" "$work/app.zip"
echo "notarizing (this takes a few minutes)..."
notary submit "$work/app.zip" --wait --timeout 2h --output-format json >"$work/result.json" || true
status=$(plutil -extract status raw "$work/result.json" 2>/dev/null || true)
if [ "$status" != Accepted ]; then
    cat "$work/result.json" >&2
    id=$(plutil -extract id raw "$work/result.json" 2>/dev/null || true)
    [ -z "$id" ] || notary log "$id" >&2
    echo "ERROR: notarization failed" >&2
    exit 1
fi
xcrun stapler staple -q "$app"
xcrun stapler validate -q "$app"
spctl --assess --type execute "$app"
rm -f "$out/LiveTranslate.zip"
ditto -c -k --keepParent "$app" "$out/LiveTranslate.zip"
echo "built $app (signed and notarized) and $out/LiveTranslate.zip"
