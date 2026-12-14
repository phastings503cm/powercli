#!/usr/bin/env bash
# Downloads the MesloLGS NF fonts (Apache License 2.0) used by the installers.
# Usage: packaging/fetch-fonts.sh DEST_DIR
set -euo pipefail
dest=${1:?usage: fetch-fonts.sh DEST_DIR}
base='https://github.com/romkatv/powerlevel10k-media/raw/master'
mkdir -p "$dest"
for style in Regular Bold Italic 'Bold Italic'; do
  name="MesloLGS NF $style.ttf"
  [ -f "$dest/$name" ] || curl -fsSL -o "$dest/$name" "$base/${name// /%20}"
done
cp "$(dirname "$0")/fonts-LICENSE.txt" "$dest/LICENSE.txt"
echo "Fonts ready in $dest"
