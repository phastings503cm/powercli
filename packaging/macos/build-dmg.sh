#!/usr/bin/env bash
# Builds dist/PowerCLI-<version>.dmg containing an Installer package with
# checkbox choices (zsh, bash, font, Terminal/iTerm2 setup).
#
# Usage: packaging/macos/build-dmg.sh [VERSION]
#
# Optional signing/notarization (all must be set to take effect):
#   MACOS_INSTALLER_IDENTITY   "Developer ID Installer: Name (TEAMID)"
#   MACOS_APP_IDENTITY         "Developer ID Application: Name (TEAMID)" (signs the DMG)
#   APPLE_ID, APPLE_TEAM_ID, APPLE_APP_PASSWORD   for notarytool
set -euo pipefail
# Keep extended attributes (and ._ AppleDouble files) out of the packages.
export COPYFILE_DISABLE=1

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
VERSION=${1:-$(tr -d '[:space:]' <"$REPO/VERSION")}
VERSION=${VERSION#v}
PKG_VERSION=${VERSION%%[-+]*}
OBJ=$REPO/obj/macos
DIST=$REPO/dist
ID=io.github.powercli

rm -rf "$OBJ"
mkdir -p "$OBJ/pkgs" "$OBJ/resources" "$DIST"

echo "==> Staging payload ($VERSION)"
SHARE=$OBJ/root-core/usr/local/share/powercli
mkdir -p "$SHARE/bin" "$SHARE/themes" "$OBJ/root-core/usr/local/bin"
cp -X "$REPO/src/shell/powercli.sh" "$SHARE/"
cp -X "$REPO/src/shell/install.sh" "$SHARE/"
cp -X "$REPO/src/shell/bin/powercli" "$SHARE/bin/"
cp -X "$REPO/src/themes/"*.theme "$SHARE/themes/"
cp -X "$HERE/uninstall.sh" "$SHARE/uninstall.sh"
printf '%s\n' "$VERSION" >"$SHARE/VERSION"
chmod 755 "$SHARE/bin/powercli" "$SHARE/install.sh" "$SHARE/uninstall.sh"
ln -s ../share/powercli/bin/powercli "$OBJ/root-core/usr/local/bin/powercli"

echo "==> Fonts"
FONTS=$OBJ/root-font/Library/Fonts
"$REPO/packaging/fetch-fonts.sh" "$OBJ/fonts"
mkdir -p "$FONTS" "$SHARE/fonts"
cp -X "$OBJ/fonts/"*.ttf "$FONTS/"
cp -X "$OBJ/fonts/LICENSE.txt" "$SHARE/fonts/LICENSE.txt"

echo "==> Component packages"
pkgbuild --root "$OBJ/root-core" --install-location / --identifier "$ID.core" \
  --version "$PKG_VERSION" --ownership recommended "$OBJ/pkgs/core.pkg"
pkgbuild --root "$OBJ/root-font" --install-location / --identifier "$ID.font" \
  --version "$PKG_VERSION" --ownership recommended "$OBJ/pkgs/font.pkg"
for part in zsh bash terminal; do
  s=$OBJ/scripts-$part
  mkdir -p "$s"
  cp -X "$HERE/scripts/common.sh" "$s/"
  cp -X "$HERE/scripts/postinstall-$part" "$s/postinstall"
  chmod 755 "$s/postinstall"
  pkgbuild --nopayload --scripts "$s" --identifier "$ID.$part" --version "$PKG_VERSION" "$OBJ/pkgs/$part.pkg"
done

echo "==> Product archive"
sed "s/@VERSION@/$PKG_VERSION/g" "$HERE/distribution.xml" >"$OBJ/distribution.xml"
cp -X "$HERE/resources/"* "$OBJ/resources/"
cp -X "$REPO/LICENSE" "$OBJ/resources/LICENSE.txt"
sign_args=()
if [ -n "${MACOS_INSTALLER_IDENTITY:-}" ]; then sign_args=(--sign "$MACOS_INSTALLER_IDENTITY"); fi
productbuild --distribution "$OBJ/distribution.xml" --resources "$OBJ/resources" \
  --package-path "$OBJ/pkgs" ${sign_args[@]+"${sign_args[@]}"} "$OBJ/Install PowerCLI.pkg"

notarize() {
  if [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ]; then
    echo "==> Notarizing $(basename "$1")"
    xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
      --password "$APPLE_APP_PASSWORD" --wait
    xcrun stapler staple "$1"
  fi
}
[ -n "${MACOS_INSTALLER_IDENTITY:-}" ] && notarize "$OBJ/Install PowerCLI.pkg"

echo "==> Disk image"
STAGE=$OBJ/dmg
mkdir -p "$STAGE"
cp -X "$OBJ/Install PowerCLI.pkg" "$STAGE/"
cp -X "$HERE/uninstall.sh" "$STAGE/Uninstall PowerCLI.command"
chmod 755 "$STAGE/Uninstall PowerCLI.command"
cp -X "$HERE/dmg-README.txt" "$STAGE/README.txt"
DMG=$DIST/PowerCLI-$VERSION.dmg
rm -f "$DMG"
hdiutil create -volname "PowerCLI $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
if [ -n "${MACOS_APP_IDENTITY:-}" ]; then
  codesign --sign "$MACOS_APP_IDENTITY" --timestamp "$DMG"
  notarize "$DMG"
fi
echo "Built $DMG"
