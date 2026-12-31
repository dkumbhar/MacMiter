#!/bin/bash
set -euo pipefail

# Script to build and package MacMiter as a standalone macOS .app bundle.
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${MACMITER_BUILD_DIR:-${PROJECT_ROOT}/build}"
APP_NAME="MacMiter.app"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}"

cd "${PROJECT_ROOT}"
# Respect the active Xcode or caller override. Fall back to the standard install if only CLT is selected.
if [ -z "${DEVELOPER_DIR:-}" ] && ! xcode-select -p 2>/dev/null | grep -q '/Contents/Developer$' && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

PLIST="${PROJECT_ROOT}/Resources/Info.plist"
/usr/bin/plutil -lint "${PLIST}" >/dev/null
EXECUTABLE_NAME="$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "${PLIST}")"
ICON_NAME="$(/usr/bin/plutil -extract CFBundleIconFile raw -o - "${PLIST}")"

MANIFEST_JSON="$(swift package dump-package)"
PLATFORM="$(printf '%s' "${MANIFEST_JSON}" | /usr/bin/plutil -extract platforms.0.platformName raw -o - -)"
MINIMUM_MACOS="$(printf '%s' "${MANIFEST_JSON}" | /usr/bin/plutil -extract platforms.0.version raw -o - -)"
if [[ "${PLATFORM}" != "macos" || ! "${MINIMUM_MACOS}" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Error: could not read the macOS minimum from Package.swift." >&2
    exit 1
fi

echo "==> Building MacMiter in release mode (macOS ${MINIMUM_MACOS} or later)..."
swift build -c release --product "${EXECUTABLE_NAME}"
RELEASE_BIN="$(swift build -c release --show-bin-path)/${EXECUTABLE_NAME}"
ICON="${PROJECT_ROOT}/Resources/${ICON_NAME}"
ARTWORK_LICENSE="${PROJECT_ROOT}/Resources/ARTWORK-LICENSE.md"
FEATURE_ICONS="${PROJECT_ROOT}/Sources/MacMiterApp/Resources/FeatureIcons"
if [ ! -f "${RELEASE_BIN}" ] || [ ! -f "${ICON}" ] || [ ! -f "${ARTWORK_LICENSE}" ] || [ ! -d "${FEATURE_ICONS}" ]; then
    echo "Error: MacMiter executable, artwork, or artwork license not found." >&2
    exit 1
fi

mkdir -p "${BUILD_DIR}"
STAGING="$(mktemp -d "${BUILD_DIR}/.macmiter-package.XXXXXX")"
trap 'rm -rf -- "${STAGING}"' EXIT
STAGED_APP="${STAGING}/${APP_NAME}"
CONTENTS_DIR="${STAGED_APP}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${RELEASE_BIN}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"
cp "${ICON}" "${RESOURCES_DIR}/${ICON_NAME}"
cp -R "${FEATURE_ICONS}" "${RESOURCES_DIR}/FeatureIcons"
cp "${ARTWORK_LICENSE}" "${RESOURCES_DIR}/ARTWORK-LICENSE.md"
cp "${PROJECT_ROOT}/LICENSE" "${PROJECT_ROOT}/THIRD_PARTY_NOTICES.md" "${RESOURCES_DIR}/"

echo "==> Preparing Info.plist..."
cp "${PLIST}" "${CONTENTS_DIR}/Info.plist"
/usr/bin/plutil -insert LSMinimumSystemVersion -string "${MINIMUM_MACOS}" "${CONTENTS_DIR}/Info.plist"

# SIGN_IDENTITY selects a certificate explicitly ("-" forces ad-hoc). Otherwise a local development identity
# named "MacMiter Local Development" is used when the keychain has one, so macOS keeps Accessibility and
# Screen Recording grants across rebuilds. Without it (for example in CI) the package is ad-hoc signed.
LOCAL_SIGN_IDENTITY="MacMiter Local Development"
if [ -z "${SIGN_IDENTITY:-}" ] && security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"${LOCAL_SIGN_IDENTITY}\""; then
    SIGN_IDENTITY="${LOCAL_SIGN_IDENTITY}"
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [ "${SIGN_IDENTITY}" = "-" ]; then
    echo "==> Ad-hoc code signing the application bundle (set SIGN_IDENTITY for stable permissions across rebuilds)..."
else
    echo "==> Code signing the application bundle with identity: ${SIGN_IDENTITY}..."
fi
codesign --force --sign "${SIGN_IDENTITY}" "${STAGED_APP}"
codesign --verify --strict "${STAGED_APP}"

# Preserve an existing app unless a complete signed replacement is ready.
PREVIOUS="${STAGING}/previous.app"
if [ -e "${APP_BUNDLE}" ]; then
    mv "${APP_BUNDLE}" "${PREVIOUS}"
fi
if ! mv "${STAGED_APP}" "${APP_BUNDLE}"; then
    if [ -e "${PREVIOUS}" ] && ! mv "${PREVIOUS}" "${APP_BUNDLE}"; then
        trap - EXIT
        echo "Error: recover the previous app from ${PREVIOUS}" >&2
    fi
    exit 1
fi

echo "==> Successfully packaged: ${APP_BUNDLE}"
echo "    You can run it with: open \"${APP_BUNDLE}\""
