# shellcheck shell=bash
# Prompt tests. Run with each shell:  bash tests/prompt_test.sh ; zsh tests/prompt_test.sh
# shellcheck disable=SC2154,SC1091,SC2016

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/powercli-test.XXXXXX")
TMP=$(cd "$TMP" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
SHELL_NAME=bash
[ -n "${ZSH_VERSION:-}" ] && SHELL_NAME=zsh

export HOME=$TMP/home
mkdir -p "$HOME"
export POWERCLI_CONFIG=$TMP/config
export POWERCLI_FORCE=1
export GIT_CONFIG_GLOBAL=$TMP/gitconfig GIT_CONFIG_NOSYSTEM=1
git config --global user.email test@example.com
git config --global user.name Test
git config --global init.defaultBranch main

. "$ROOT/src/shell/powercli.sh"

PASS=0 FAIL=0
plain() { # visible text of the prompt: drop escapes and markers
  printf '%s' "$_pcl_ps1" | sed -e 's/\x1b\[[0-9;]*m//g' -e 's/%{//g' -e 's/%}//g' | tr -d '\001\002'
}
render() { (exit "${1:-0}"); _pcl_prompt; }
expect() { # DESCRIPTION SUBSTRING
  case "$(plain)" in
    *"$2"*) PASS=$((PASS + 1)) ;;
    *) FAIL=$((FAIL + 1)); printf '[%s] FAIL: %s\n  wanted: %s\n  got:    %s\n' "$SHELL_NAME" "$1" "$2" "$(plain)" ;;
  esac
}
reject() {
  case "$(plain)" in
    *"$2"*) FAIL=$((FAIL + 1)); printf '[%s] FAIL: %s\n  did not want: %s\n  got: %s\n' "$SHELL_NAME" "$1" "$2" "$(plain)" ;;
    *) PASS=$((PASS + 1)) ;;
  esac
}

# --- cwd
cd "$HOME" || exit 1
render
expect "home shows ~" " ~ "
mkdir -p "$HOME/a/b/c/d/e/f"
cd "$HOME/a/b/c/d/e/f" || exit 1
render
expect "deep path is shortened" "… "
expect "last dir shown" " f "
reject "early dir hidden" " a "
cd / && render
expect "root dir" " / "

# --- exit status
cd "$HOME" || exit 1
render 3
expect "failed exit code shown" "✘ 3"
render 0
reject "no exit segment on success" "✘"

# --- git
REPO=$TMP/repo
git init -q "$REPO"
cd "$REPO" || exit 1
echo one >a.txt
git add a.txt && git commit -qm init
render
expect "branch shown" "main"
reject "clean repo has no counts" "✎"
echo two >>a.txt
echo new >b.txt
render
expect "modified file count" "1✎"
expect "untracked count" "1+"
git add a.txt
render
expect "staged count" "1✔"
git stash -q
render
expect "stash count" "1⚑"
git checkout -q --detach
render
expect "detached head" "➦"
git checkout -q main

# branch names must never be evaluated by the shell
git checkout -qb 'feat/$(touch${IFS}PWNED)%d'
render
expect "odd branch name rendered literally" 'feat/$(touch${IFS}PWNED)'
if [ -n "${ZSH_VERSION:-}" ]; then
  expect "percent escaped for zsh" '%%d'
fi
[ -e PWNED ] && { FAIL=$((FAIL + 1)); echo "[$SHELL_NAME] FAIL: branch name was executed"; }

# --- config / themes / glyphs
printf "POWERCLI_GLYPHS='ascii'\nPOWERCLI_SEGMENTS='cwd git root'\n" >"$POWERCLI_CONFIG"
_pcl_reload
render
expect "ascii glyph mode" "1?"
reject "no user segment when removed" " $_pcl_user "
for t in "$ROOT"/src/themes/*.theme; do
  t=${t##*/}
  _pcl_load_theme "${t%.theme}"
  [ -n "$_pcl_t_CWD_FG" ] && [ -n "$_pcl_t_TERM_BACKGROUND" ] || {
    FAIL=$((FAIL + 1)); echo "[$SHELL_NAME] FAIL: theme $t incomplete"; }
done

# --- hooks installed
if [ -n "${ZSH_VERSION:-}" ]; then
  case " ${precmd_functions[*]} " in *" _pcl_prompt "*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "[zsh] FAIL: precmd hook" ;; esac
else
  case "$PROMPT_COMMAND" in _pcl_prompt*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "[bash] FAIL: PROMPT_COMMAND" ;; esac
fi

echo "[$SHELL_NAME] $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
