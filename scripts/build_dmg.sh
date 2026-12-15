#!/usr/bin/env bash
#
# OpenDive release builder.
#
# Preferred path: xcodebuild archive of OpenDive.xcodeproj when Xcode is
# installed. Fallback (and developer path): SwiftPM release build, assembled into
# a proper .app bundle with Info.plist, icon, entitlements and SPM resource
# bundles. Both paths finish with ad-hoc signing (or Developer ID signing when
# OPENDIVE_SIGN_IDENTITY is provided), optional notarization and a .dmg.
#
# Environment:
#   OPENDIVE_VERSION             marketing version (default 0.1.0)
#   OPENDIVE_BUILD_NUMBER        CFBundleVersion (default 1)
#   OPENDIVE_ARCH                architecture label (default uname -m)
#   OPENDIVE_SWIFT_FLAGS         extra flags for swift build (space-separated)
#   OPENDIVE_USE_XCODEBUILD      auto (default) | 1 | 0
#   OPENDIVE_DMG_FORMAT          UDRO (default, ~22MB) | UDZO (~10MB)
#   OPENDIVE_KEEP_BUILD_APP      set 1 to keep build/OpenDive.app; default removes
#                                duplicate build copies so Spotlight/Launchpad only
#                                shows /Applications/OpenDive.app after installation
#   OPENDIVE_SIGN_IDENTITY       Developer ID Application identity for release signing
#   NOTARYTOOL_PROFILE           notarytool keychain profile (preferred)
#   APPLE_ID / APP_SPECIFIC_PASSWORD / TEAM_ID   alternative notarytool credentials
#   CREATE_DMG_BIN               explicit create-dmg path

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="${OPENDIVE_VERSION:-0.1.0}"
BUILD_NUMBER="${OPENDIVE_BUILD_NUMBER:-1}"
ARCH_LABEL="${OPENDIVE_ARCH:-$(uname -m)}"
EXECUTABLE="OpenDive"
APP_NAME="OpenDive.app"
BUILD_ROOT="${OPENDIVE_BUILD_DIR:-$ROOT/build}"
DIST_DIR="${OPENDIVE_DIST_DIR:-$ROOT/dist}"
APP_DIR="$BUILD_ROOT/$APP_NAME"
DMG_NAME="OpenDive-v${VERSION}-${ARCH_LABEL}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
DMG_FORMAT="${OPENDIVE_DMG_FORMAT:-UDRO}"
SIGN_IDENTITY="${OPENDIVE_SIGN_IDENTITY:-${DEVELOPER_ID_IDENTITY:-}}"
ENTITLEMENTS="$ROOT/Resources/OpenDive.entitlements"
INFO_PLIST="$ROOT/Resources/Info.plist"

log() { printf '==> %s\n' "$*"; }

SWIFT_FLAGS=()
if [[ -n "${OPENDIVE_SWIFT_FLAGS:-}" ]]; then
    # Intentionally word-split: callers pass multiple SwiftPM flags.
    # shellcheck disable=SC2206
    SWIFT_FLAGS=(${OPENDIVE_SWIFT_FLAGS})
fi

rm -rf "$APP_DIR"
mkdir -p "$BUILD_ROOT" "$DIST_DIR"

BUILT_WITH_XCODE=0
USE_XCODE="${OPENDIVE_USE_XCODEBUILD:-auto}"
if [[ "$USE_XCODE" != "0" ]] \
    && command -v xcodebuild >/dev/null 2>&1 \
    && [[ -d "$ROOT/OpenDive.xcodeproj" ]] \
    && xcodebuild -version >/dev/null 2>&1; then
    log "Building with xcodebuild archive (OpenDive.xcodeproj)"
    ARCHIVE_PATH="$BUILD_ROOT/OpenDive.xcarchive"
    rm -rf "$ARCHIVE_PATH"
    xcodebuild \
        -project "$ROOT/OpenDive.xcodeproj" \
        -scheme OpenDive \
        -configuration Release \
        -destination 'generic/platform=macOS' \
        -archivePath "$ARCHIVE_PATH" \
        ARCHS=arm64 \
        ONLY_ACTIVE_ARCH=NO \
        CODE_SIGNING_ALLOWED=NO \
        CODE_SIGNING_REQUIRED=NO \
        archive
    SOURCE_APP="$ARCHIVE_PATH/Products/Applications/$APP_NAME"
    if [[ ! -d "$SOURCE_APP" ]]; then
        echo "error: xcodebuild archive did not produce $SOURCE_APP" >&2
        exit 1
    fi
    cp -R "$SOURCE_APP" "$APP_DIR"
    BUILT_WITH_XCODE=1
else
    log "Building with SwiftPM release"
    swift build -c release --product "$EXECUTABLE" "${SWIFT_FLAGS[@]}"
    BIN_DIR="$(swift build -c release "${SWIFT_FLAGS[@]}" --show-bin-path)"
    mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
    cp "$BIN_DIR/$EXECUTABLE" "$APP_DIR/Contents/MacOS/$EXECUTABLE"
    chmod +x "$APP_DIR/Contents/MacOS/$EXECUTABLE"
    cp "$INFO_PLIST" "$APP_DIR/Contents/Info.plist"
    cp "$ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
    shopt -s nullglob
    for bundle in "$BIN_DIR"/*.bundle; do
        cp -R "$bundle" "$APP_DIR/Contents/Resources/"
    done
    shopt -u nullglob
    printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"
fi

log "Applying bundle version and resources"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP_DIR/Contents/Info.plist"
if [[ ! -f "$APP_DIR/Contents/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
for resource in LICENSE THIRD_PARTY_LICENSES.md README.md; do
    if [[ -f "$ROOT/$resource" ]]; then
        cp "$ROOT/$resource" "$APP_DIR/Contents/Resources/$resource"
    fi
done

if [[ "$BUILT_WITH_XCODE" == "0" ]]; then
    # The SwiftPM resource bundle lookup also consults Bundle.main.resourceURL;
    # guard against any future change that puts the accessor bundle elsewhere.
    if [[ ! -d "$APP_DIR/Contents/Resources/OpenDive_OpenDiveKit.bundle" ]]; then
        echo "error: OpenDive_OpenDiveKit.bundle was not copied into the app" >&2
        exit 1
    fi
fi
if [[ ! -d "$APP_DIR/Contents/Resources/FluidAudio_LuxTtsG2pResources.bundle" ]]; then
    echo "warning: FluidAudio_LuxTtsG2pResources.bundle not found in app resources" >&2
fi

log "Signing $APP_NAME"
if [[ -n "$SIGN_IDENTITY" ]]; then
    codesign --force --deep --sign "$SIGN_IDENTITY" \
        --entitlements "$ENTITLEMENTS" --options runtime "$APP_DIR"
else
    # Open-source local build: ad-hoc signature with hardened runtime and
    # microphone entitlement. No Developer ID or Apple account required.
    codesign --force --deep --sign - \
        --entitlements "$ENTITLEMENTS" --options runtime "$APP_DIR"
fi
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

notarize_if_configured() {
    local artifact="$1"
    local profile="${NOTARYTOOL_PROFILE:-}"
    if [[ -z "$SIGN_IDENTITY" || "$SIGN_IDENTITY" == "-" ]]; then
        return 0
    fi
    if [[ -n "$profile" ]]; then
        xcrun notarytool submit "$artifact" --keychain-profile "$profile" --wait
        return 0
    fi
    if [[ -n "${APPLE_ID:-}" && -n "${APP_SPECIFIC_PASSWORD:-}" && -n "${TEAM_ID:-}" ]]; then
        xcrun notarytool submit "$artifact" \
            --apple-id "$APPLE_ID" \
            --password "$APP_SPECIFIC_PASSWORD" \
            --team-id "$TEAM_ID" --wait
        return 0
    fi
    return 0
}

if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
    if [[ -n "${NOTARYTOOL_PROFILE:-}" || ( -n "${APPLE_ID:-}" && -n "${APP_SPECIFIC_PASSWORD:-}" && -n "${TEAM_ID:-}" ) ]]; then
        log "Notarizing app"
        ZIP_PATH="$BUILD_ROOT/OpenDive-notarize.zip"
        rm -f "$ZIP_PATH"
        ditto -c -k --keepParent "$APP_DIR" "$ZIP_PATH"
        notarize_if_configured "$ZIP_PATH"
        xcrun stapler staple "$APP_DIR"
        codesign --verify --deep --strict "$APP_DIR"
    else
        log "Skipping notarization (no NOTARYTOOL_PROFILE or APPLE_ID credentials)"
    fi
else
    log "Ad-hoc build: skipping Apple notarization"
fi

log "Creating DMG"
rm -f "$DMG_PATH"
STAGE="$BUILD_ROOT/dmg-stage"
rm -rf "$STAGE"
CREATE_DMG="${CREATE_DMG_BIN:-$(command -v create-dmg || true)}"
DMG_CREATED=0
if [[ -n "$CREATE_DMG" ]]; then
    # A clean source folder keeps our staged Applications symlink out of
    # create-dmg's own layout logic.
    mkdir -p "$STAGE"
    cp -R "$APP_DIR" "$STAGE/"
    if "$CREATE_DMG" \
        --volname "OpenDive $VERSION" \
        --volicon "$ROOT/Resources/AppIcon.icns" \
        --window-pos 200 120 \
        --window-size 660 420 \
        --icon-size 120 \
        --icon "$APP_NAME" 180 180 \
        --hide-extension "$APP_NAME" \
        --app-drop-link 480 180 \
        "$DMG_PATH" "$STAGE"; then
        DMG_CREATED=1
    else
        rm -f "$DMG_PATH"
    fi
fi

if [[ "$DMG_CREATED" != "1" ]]; then
    rm -rf "$STAGE"
    mkdir -p "$STAGE"
    cp -R "$APP_DIR" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    if command -v SetFile >/dev/null 2>&1; then
        cp "$ROOT/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
        SetFile -a C "$STAGE" || true
    fi
    # Standard UDIF image. This preserves the app's code signature and xattrs.
    # (Avoid hdiutil makehybrid: HFS hybrid catalog metadata adds FinderInfo
    # xattrs to every file, which invalidates strict codesign verification
    # after mounting.)
    hdiutil create \
        -volname "OpenDive $VERSION" \
        -srcfolder "$STAGE" \
        -ov -format "$DMG_FORMAT" \
        "$DMG_PATH"
fi

if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --sign "$SIGN_IDENTITY" "$DMG_PATH"
    if [[ -n "${NOTARYTOOL_PROFILE:-}" || ( -n "${APPLE_ID:-}" && -n "${APP_SPECIFIC_PASSWORD:-}" && -n "${TEAM_ID:-}" ) ]]; then
        log "Notarizing DMG"
        notarize_if_configured "$DMG_PATH"
        xcrun stapler staple "$DMG_PATH" || true
    fi
fi

log "Verifying DMG"
hdiutil verify "$DMG_PATH" >/dev/null
log "Built app: $APP_DIR"
log "Built dmg: $DMG_PATH"
ls -lh "$DMG_PATH"
du -sh "$APP_DIR"

if [[ "${OPENDIVE_KEEP_BUILD_APP:-0}" != "1" ]]; then
    # The DMG is the deliverable. Leaving a second app bundle inside build/
    # makes Spotlight/Launchpad show stale OpenDive copies and confuses which
    # one to open. Install the app from the DMG (or copy it before this cleanup
    # with OPENDIVE_KEEP_BUILD_APP=1), then this script leaves only the DMG.
    log "Removing build app copies to prevent duplicate Spotlight/Launchpad entries"
    rm -rf "$APP_DIR" "$BUILD_ROOT/dmg-stage"
fi
