#!/bin/sh
# Build Live Translate.app (this Mac's architecture) into dist/.
#
#   build/make-app.sh [--notarize]
#
# The app is ad-hoc signed, for use on this Mac. With --notarize it is signed
# with a Developer ID, sent to Apple for notarization, and has the ticket
# stapled to it. That needs APPLE_IDENTITY and NOTARY_PROFILE, from the
# environment or signing.env beside this script (see signing.env.example).
#
# GigaAM-v4 runs on its Python engine: the app carries python/worker.py and
# runs it with the project's .venv (see the README), recorded as LTPython.
# Later the app bundles its own Python (python-build-standalone with MLX only),
# while any model still runs on one.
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
profile=$(setting NOTARY_PROFILE)
if [ -n "$notarize" ] && { [ -z "$identity" ] || [ -z "$profile" ]; }; then
    echo "ERROR: --notarize needs APPLE_IDENTITY and NOTARY_PROFILE in $here/signing.env" >&2
    exit 1
fi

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
cp "$here/AppIcon.icns" "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/python"
cp "$pkg/python/worker.py" "$app/Contents/Resources/python/"
if [ -x "$pkg/.venv/bin/python" ]; then
    plutil -insert LTPython -string "$pkg/.venv/bin/python" "$app/Contents/Info.plist"
else
    echo "note: no $pkg/.venv: the app will have no engine for GigaAM (see the README)" >&2
fi
xattr -cr "$app"

if [ -z "$notarize" ]; then
    codesign --force --timestamp=none -s - "$app"
    codesign --verify --deep --strict "$app"
    echo "built $app (ad-hoc signed)"
    exit 0
fi
codesign --force --options runtime --timestamp --sign "$identity" "$app"
codesign --verify --deep --strict "$app"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ditto -c -k --keepParent "$app" "$work/app.zip"
echo "notarizing (this takes a few minutes)..."
xcrun notarytool submit "$work/app.zip" --keychain-profile "$profile" --wait \
    --output-format json >"$work/result.json" || true
status=$(plutil -extract status raw "$work/result.json" 2>/dev/null || true)
if [ "$status" != Accepted ]; then
    cat "$work/result.json" >&2
    id=$(plutil -extract id raw "$work/result.json" 2>/dev/null || true)
    [ -z "$id" ] || xcrun notarytool log "$id" --keychain-profile "$profile" >&2
    echo "ERROR: notarization failed" >&2
    exit 1
fi
xcrun stapler staple -q "$app"
xcrun stapler validate -q "$app"
spctl --assess --type execute "$app"
echo "built $app (signed and notarized)"
