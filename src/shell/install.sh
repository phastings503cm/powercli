#!/usr/bin/env bash
# PowerCLI installer for macOS, Linux and WSL.
#
#   ./install.sh                      interactive install into ~/.local/share/powercli
#   ./install.sh --yes --theme nord   unattended
#
# Options:
#   --prefix DIR        install directory (default: ~/.local/share/powercli)
#   --theme NAME        theme to select (default: keep current, else classic)
#   --shells LIST       auto | bash | zsh | bash,zsh | none (default: auto)
#   --font / --no-font  install the bundled MesloLGS NF font (default: yes on macOS/Linux)
#   --terminal / --no-terminal
#                       configure Terminal.app and iTerm2 (macOS, default: yes)
#   --yes, -y           don't ask questions
set -eu

SRC=$(cd "$(dirname "$0")" && pwd)
PREFIX=${XDG_DATA_HOME:-$HOME/.local/share}/powercli
THEME=
SHELLS=auto
FONT=auto
TERMINAL=auto
YES=

while [ $# -gt 0 ]; do
  case $1 in
    --prefix) PREFIX=$2; shift ;;
    --prefix=*) PREFIX=${1#*=} ;;
    --theme) THEME=$2; shift ;;
    --theme=*) THEME=${1#*=} ;;
    --shells) SHELLS=$2; shift ;;
    --shells=*) SHELLS=${1#*=} ;;
    --font) FONT=1 ;;
    --no-font) FONT=0 ;;
    --terminal) TERMINAL=1 ;;
    --no-terminal) TERMINAL=0 ;;
    -y | --yes) YES=1 ;;
    -h | --help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# Locate the payload: either the installed layout or the source tree.
THEMES_SRC=$SRC/themes
[ -d "$THEMES_SRC" ] || THEMES_SRC=$SRC/../themes
[ -d "$THEMES_SRC" ] || { echo "themes not found next to $0" >&2; exit 1; }
FONTS_SRC=
for d in "$SRC/fonts" "$SRC/../fonts"; do [ -d "$d" ] && FONTS_SRC=$d && break; done
VERSION_FILE=
for f in "$SRC/VERSION" "$SRC/../VERSION" "$SRC/../../VERSION"; do [ -f "$f" ] && VERSION_FILE=$f && break; done

is_macos() { [ "$(uname -s)" = Darwin ]; }
is_wsl() { grep -qi microsoft /proc/version 2>/dev/null; }
interactive() { [ -z "$YES" ] && [ -t 0 ]; }

ask_yn() { # QUESTION DEFAULT(y|n)
  local a
  if ! interactive; then [ "$2" = y ]; return; fi
  printf '%s [%s] ' "$1" "$([ "$2" = y ] && echo Y/n || echo y/N)"
  read -r a
  a=${a:-$2}
  case $a in y | Y | yes) return 0 ;; *) return 1 ;; esac
}

echo "Installing PowerCLI $(cat "$VERSION_FILE" 2>/dev/null || echo dev) into $PREFIX"

# Don't install over the source tree we're running from.
if [ "$(cd "$SRC" && pwd -P)" != "$(mkdir -p "$PREFIX" && cd "$PREFIX" && pwd -P)" ]; then
  rm -rf "${PREFIX:?}/themes" "${PREFIX:?}/bin"
  mkdir -p "$PREFIX/bin" "$PREFIX/themes"
  cp "$SRC/powercli.sh" "$PREFIX/powercli.sh"
  cp "$SRC/bin/powercli" "$PREFIX/bin/powercli"
  cp "$SRC/install.sh" "$PREFIX/install.sh"
  cp "$THEMES_SRC"/*.theme "$PREFIX/themes/"
  if [ -n "$FONTS_SRC" ] && ls "$FONTS_SRC"/*.ttf >/dev/null 2>&1; then
    mkdir -p "$PREFIX/fonts"
    cp "$FONTS_SRC"/* "$PREFIX/fonts/"
  fi
  [ -n "$VERSION_FILE" ] && cp "$VERSION_FILE" "$PREFIX/VERSION"
fi
# Files copied from a Windows drive (WSL) arrive with odd modes.
chmod 755 "$PREFIX/bin/powercli" "$PREFIX/install.sh"
chmod 644 "$PREFIX/powercli.sh" "$PREFIX"/themes/*.theme

# A convenience symlink on PATH.
mkdir -p "$HOME/.local/bin"
ln -sf "$PREFIX/bin/powercli" "$HOME/.local/bin/powercli"

PCL="$PREFIX/bin/powercli"

# Theme
if [ -z "$THEME" ] && interactive; then
  echo
  echo "Available themes:"
  "$PCL" theme list
  printf 'Theme [%s]: ' "$("$PCL" theme current)"
  read -r THEME
fi
if [ -n "$THEME" ]; then
  "$PCL" theme set "$THEME" >/dev/null || { echo "unknown theme '$THEME', keeping $("$PCL" theme current)" >&2; }
fi
echo "Theme: $("$PCL" theme current)"

# Shell integration
case $SHELLS in
  none) ;;
  auto) "$PCL" init auto ;;
  *)
    for s in $(echo "$SHELLS" | tr ',' ' '); do "$PCL" init "$s"; done
    ;;
esac

# Font
if [ "$FONT" = auto ]; then
  if is_wsl || [ -z "$FONTS_SRC" ]; then FONT=0
  elif ask_yn "Install the MesloLGS NF powerline font?" y; then FONT=1
  else FONT=0; fi
fi
[ "$FONT" = 1 ] && { "$PCL" font || true; }

# Terminal colors and font (macOS)
if is_macos; then
  if [ "$TERMINAL" = auto ]; then
    if ask_yn "Set Terminal.app and iTerm2 to use the font and theme colors?" y; then TERMINAL=1; else TERMINAL=0; fi
  fi
  [ "$TERMINAL" = 1 ] && { "$PCL" terminal all || true; }
fi

echo
echo "Done. Open a new terminal, or run:  exec \$SHELL -l"
echo "Change themes any time with:        powercli theme list"
