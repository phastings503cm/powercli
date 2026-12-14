#!/bin/bash
# Removes a system-wide PowerCLI install made by the macOS package.
# Your settings in ~/.config/powercli are kept.
set -u
PREFIX=/usr/local/share/powercli

echo "This removes PowerCLI from /usr/local and from your shell startup files."
if [ -t 0 ]; then
  printf 'Continue? [y/N] '
  read -r a
  case $a in y | Y | yes) ;; *) echo "Cancelled."; exit 0 ;; esac
fi

# Shell rc files belong to the user, so run deinit without sudo.
if [ "$(id -u)" = 0 ] && [ -n "${SUDO_USER:-}" ]; then
  sudo -u "$SUDO_USER" -H "$PREFIX/bin/powercli" deinit 2>/dev/null || true
elif [ -x "$PREFIX/bin/powercli" ]; then
  "$PREFIX/bin/powercli" deinit || true
fi
rm -f "$HOME/Library/Application Support/iTerm2/DynamicProfiles/powercli.json" 2>/dev/null

echo "Removing files (administrator password required)..."
sudo /bin/sh -c "
  rm -rf '$PREFIX' /usr/local/bin/powercli
  rm -f /Library/Fonts/'MesloLGS NF Regular.ttf' /Library/Fonts/'MesloLGS NF Bold.ttf' \
        /Library/Fonts/'MesloLGS NF Italic.ttf' /Library/Fonts/'MesloLGS NF Bold Italic.ttf'
  for p in core font zsh bash terminal; do pkgutil --forget io.github.powercli.\$p >/dev/null 2>&1; done
"
echo "PowerCLI has been removed. Open a new terminal window."
