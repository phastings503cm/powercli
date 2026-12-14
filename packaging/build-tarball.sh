#!/usr/bin/env bash
# Builds dist/powercli-<version>.tar.gz for Linux, WSL and manual macOS installs.
#   tar xzf powercli-<version>.tar.gz && ./powercli-<version>/install.sh
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
VERSION=${1:-$(tr -d '[:space:]' <"$REPO/VERSION")}
VERSION=${VERSION#v}
NAME=powercli-$VERSION
OBJ=$REPO/obj/tarball
rm -rf "$OBJ"
mkdir -p "$OBJ/$NAME/bin" "$OBJ/$NAME/themes" "$REPO/dist"
cp "$REPO/src/shell/powercli.sh" "$REPO/src/shell/install.sh" "$OBJ/$NAME/"
cp "$REPO/src/shell/bin/powercli" "$OBJ/$NAME/bin/"
cp "$REPO/src/themes/"*.theme "$OBJ/$NAME/themes/"
cp "$REPO/LICENSE" "$REPO/README.md" "$OBJ/$NAME/"
printf '%s\n' "$VERSION" >"$OBJ/$NAME/VERSION"
"$REPO/packaging/fetch-fonts.sh" "$OBJ/$NAME/fonts"
chmod 755 "$OBJ/$NAME/install.sh" "$OBJ/$NAME/bin/powercli"
tar -C "$OBJ" -czf "$REPO/dist/$NAME.tar.gz" "$NAME"
echo "Built dist/$NAME.tar.gz"
