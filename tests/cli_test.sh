#!/usr/bin/env bash
# End-to-end test of install.sh and the powercli CLI in a throwaway HOME.
# shellcheck disable=SC2016
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/powercli-cli.XXXXXX")
TMP=$(cd "$TMP" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
unset XDG_CONFIG_HOME XDG_DATA_HOME ZDOTDIR POWERCLI_CONFIG POWERCLI_HOME
export HOME=$TMP/home
mkdir -p "$HOME"
echo 'existing line' >"$HOME/.bashrc"
PASS=0 FAIL=0
check() { # DESCRIPTION COMMAND...
  local d=$1; shift
  if "$@" >/dev/null 2>&1; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $d"; fi
}

"$ROOT/src/shell/install.sh" --yes --theme nord --shells bash,zsh --no-font --no-terminal >"$TMP/install.log" 2>&1 ||
  { echo "install.sh failed:"; cat "$TMP/install.log"; exit 1; }
P=$HOME/.local/share/powercli
PCL=$P/bin/powercli

check "files installed" test -f "$P/powercli.sh" -a -x "$PCL" -a -f "$P/themes/dracula.theme"
check "symlink on PATH dir" test -L "$HOME/.local/bin/powercli"
check "theme chosen at install" test "$("$PCL" theme current)" = nord
check "bashrc block added" grep -qF '# >>> powercli >>>' "$HOME/.bashrc"
check "bashrc kept user content" grep -qx 'existing line' "$HOME/.bashrc"
check "zshrc block added" grep -qF '# >>> powercli >>>' "$HOME/.zshrc"
check "block sources installed copy" grep -qF "$P/powercli.sh" "$HOME/.bashrc"

"$PCL" init bash >/dev/null
check "init is idempotent" test "$(grep -cF '# >>> powercli >>>' "$HOME/.bashrc")" = 1

check "theme set" "$PCL" theme set dracula
check "theme persisted" test "$("$PCL" theme current)" = dracula
check "unknown theme rejected" bash -c '! "$1" theme set nope' _ "$PCL"
check "theme list names themes" bash -c '"$1" theme list --plain | grep -q gruvbox' _ "$PCL"
check "preview renders" bash -c '"$1" theme preview nord | grep -q project' _ "$PCL"
check "config set glyphs" "$PCL" config set glyphs ascii
check "config get glyphs" test "$("$PCL" config get glyphs)" = ascii
check "config rejects bad glyphs" bash -c '! "$1" config set glyphs fancy' _ "$PCL"
check "config value with quote" "$PCL" config set segments "cwd git root"
check "config value read back" test "$("$PCL" config get segments)" = "cwd git root"
check "doctor runs" "$PCL" doctor
check "version" test "$("$PCL" version)" = "$(tr -d '[:space:]' <"$ROOT/VERSION")"

# The installed prompt loads and renders in an interactive-style shell.
out=$(POWERCLI_FORCE=1 bash -c '. "$1/powercli.sh"; cd /; _pcl_prompt; printf %s "$_pcl_ps1"' _ "$P")
case $out in *' / '*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: installed prompt renders" ;; esac

"$PCL" deinit >/dev/null
check "deinit removes bash block" bash -c '! grep -qF "powercli" "$1/.bashrc"' _ "$HOME"
check "deinit keeps user content" grep -qx 'existing line' "$HOME/.bashrc"
check "deinit removes zsh block" bash -c '! grep -qF "powercli" "$1/.zshrc"' _ "$HOME"

"$PCL" uninstall --yes >/dev/null
check "uninstall removes files" test ! -e "$P"

# The Windows MSI layout: <InstallDir>/unix/{install.sh,...} with themes in <InstallDir>/themes.
# Install-PowerCliWsl runs: wsl --cd <InstallDir>\unix --exec sh -c '... bash ./install.sh ...'
W=$TMP/win
mkdir -p "$W/unix/bin" "$W/themes"
cp "$ROOT/src/shell/powercli.sh" "$ROOT/src/shell/install.sh" "$W/unix/"
cp "$ROOT/src/shell/bin/powercli" "$W/unix/bin/"
cp "$ROOT/src/themes/"*.theme "$W/themes/"
chmod 644 "$W/unix/install.sh" "$W/unix/bin/powercli" # drvfs-style odd modes
(cd "$W/unix" && sh -c 'command -v bash >/dev/null 2>&1 || exit 3; exec bash ./install.sh --yes --no-font --no-terminal --theme $1' sh gruvbox) >"$TMP/wsl.log" 2>&1
check "WSL-layout install succeeds" grep -q 'Done' "$TMP/wsl.log"
check "WSL-layout theme applied" test "$("$PCL" theme current)" = gruvbox
check "WSL-layout CLI executable" test -x "$PCL"
check "WSL-style theme switch" sh -c 'p=$HOME/.local/share/powercli/bin/powercli; [ -x $p ] || exit 4; exec $p theme set $1' sh dracula
check "WSL-style uninstall" sh -c 'p=$HOME/.local/share/powercli/bin/powercli; [ -x $p ] || exit 0; exec $p uninstall --yes'

echo "[cli] $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
