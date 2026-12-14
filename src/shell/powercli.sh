# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154,SC1007,SC2016,SC2317
#
# PowerCLI — a powerline-style prompt with git status for bash and zsh.
#
# Source this file from ~/.bashrc, ~/.bash_profile or ~/.zshrc:
#     . /path/to/powercli/powercli.sh
#
# Works with bash 3.2+ (the macOS default) and zsh 5+. Settings live in
# ~/.config/powercli/config; change them with the `powercli` command.
#
# Usage as a library (no prompt hook):
#     . powercli.sh --preview [THEME]   print a sample prompt and return

_pcl_mode=hook
case "${1:-}" in
  --preview) _pcl_mode=preview ;;
  --lib) _pcl_mode=lib ;;
esac

# Only hook into interactive shells (a login .bash_profile may be read by
# non-interactive shells too). POWERCLI_FORCE=1 overrides this for tests.
if [ "$_pcl_mode" = hook ] && [ -z "${POWERCLI_FORCE:-}" ]; then
  case $- in
    *i*) ;;
    *) return 0 2>/dev/null || exit 0 ;;
  esac
fi

# ---------------------------------------------------------------- location
if [ -z "${POWERCLI_HOME:-}" ] || [ ! -r "$POWERCLI_HOME/powercli.sh" ]; then
  if [ -n "${BASH_VERSION:-}" ]; then
    POWERCLI_HOME=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  elif [ -n "${ZSH_VERSION:-}" ]; then
    eval 'POWERCLI_HOME=${${(%):-%x}:A:h}'
  fi
fi
export POWERCLI_HOME

case ":$PATH:" in
  *":$POWERCLI_HOME/bin:"*) ;;
  *) [ -d "$POWERCLI_HOME/bin" ] && PATH="$POWERCLI_HOME/bin:$PATH" ;;
esac

# ------------------------------------------------------------------ config
_pcl_config_file() {
  printf '%s' "${POWERCLI_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/powercli/config}"
}

_pcl_load_config() {
  # Reset to defaults first so removed settings take effect on reload.
  POWERCLI_THEME=classic
  POWERCLI_GLYPHS=powerline
  POWERCLI_SEGMENTS='venv user host ssh cwd readonly git jobs exit root'
  POWERCLI_CWD_DEPTH=4
  POWERCLI_NEWLINE=0
  POWERCLI_GIT_UNTRACKED=1
  local f
  f=$(_pcl_config_file)
  # shellcheck disable=SC1090
  [ -r "$f" ] && . "$f"
  # Environment overrides (handy for one-off testing).
  [ -n "${POWERCLI_THEME_OVERRIDE:-}" ] && POWERCLI_THEME=$POWERCLI_THEME_OVERRIDE
  return 0
}

# Echo the path of a theme file, searching user themes first.
_pcl_theme_path() {
  local d
  for d in "${XDG_CONFIG_HOME:-$HOME/.config}/powercli/themes" "$POWERCLI_HOME/themes" "$POWERCLI_HOME/../themes"; do
    if [ -r "$d/$1.theme" ]; then
      printf '%s' "$d/$1.theme"
      return 0
    fi
  done
  return 1
}

# Read KEY=VALUE lines into _pcl_t_KEY variables. The classic theme is
# loaded first so that custom themes only need to override some keys.
_pcl_load_theme() {
  local f line k v base
  base=$(_pcl_theme_path classic)
  f=$(_pcl_theme_path "$1") || f=$base
  for f in "$base" "$f"; do
    [ -r "$f" ] || continue
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%$'\r'}
      case $line in '' | '#'*) continue ;; esac
      k=${line%%=*}
      v=${line#*=}
      case $k in '' | *[!A-Za-z0-9_]*) continue ;; esac
      eval "_pcl_t_$k=\$v"
    done <"$f"
  done
}

_pcl_set_glyphs() {
  case $POWERCLI_GLYPHS in
    ascii)
      _pcl_sep='' _pcl_thin='/' _pcl_branch='' _pcl_lock='RO' _pcl_detached='@'
      _pcl_ahead='^' _pcl_behind='v' _pcl_staged='+' _pcl_notstaged='*'
      _pcl_untracked='?' _pcl_conflicted='!' _pcl_stash='S' _pcl_fail='x'
      _pcl_jobs='&' _pcl_ssh='SSH' _pcl_ellipsis='...'
      ;;
    *)
      # U+E0B0 U+E0B1 U+E0A0 U+E0A2 from the Powerline private-use area,
      # written as UTF-8 octal escapes so bash 3.2 can read them.
      _pcl_sep=$'\356\202\260'
      _pcl_thin=$'\356\202\261'
      _pcl_branch=$'\356\202\240 '
      _pcl_lock=$'\356\202\242'
      _pcl_detached='➦ '
      _pcl_ahead='⬆' _pcl_behind='⬇' _pcl_staged='✔' _pcl_notstaged='✎'
      _pcl_untracked='+' _pcl_conflicted='✼' _pcl_stash='⚑' _pcl_fail='✘'
      _pcl_jobs='⚙' _pcl_ssh='⌁' _pcl_ellipsis='…'
      ;;
  esac
}

# ------------------------------------------------------------ rendering
_pcl_E=$'\033'
if [ -n "${ZSH_VERSION:-}" ]; then
  _pcl_o='%{' _pcl_c='%}'
else
  _pcl_o=$'\001' _pcl_c=$'\002'
fi
[ "$_pcl_mode" = preview ] && _pcl_o='' _pcl_c=''

_pcl_fg() { _pcl_out="$_pcl_out$_pcl_o${_pcl_E}[38;5;${1}m$_pcl_c"; }
_pcl_bg() { _pcl_out="$_pcl_out$_pcl_o${_pcl_E}[48;5;${1}m$_pcl_c"; }
_pcl_reset() { _pcl_out="$_pcl_out$_pcl_o${_pcl_E}[0m$_pcl_c"; }

# Make dynamic text safe for the prompt. Bash expands PS1 via '${_pcl_ps1}'
# so its contents are never re-parsed; zsh still interprets '%'.
_pcl_txt() {
  if [ -n "${ZSH_VERSION:-}" ] && [ "$_pcl_mode" != preview ]; then
    _pcl_x=${1//\%/%%}
  else
    _pcl_x=$1
  fi
}

# _pcl_seg BG FG TEXT — append one powerline segment.
_pcl_seg() {
  _pcl_txt "$3"
  if [ -n "$_pcl_pbg" ]; then
    _pcl_bg "$1"
    if [ "$_pcl_pbg" = "$1" ]; then
      _pcl_fg "$_pcl_t_SEPARATOR_FG"
      _pcl_out="$_pcl_out$_pcl_thin"
    else
      _pcl_fg "$_pcl_pbg"
      _pcl_out="$_pcl_out$_pcl_sep"
    fi
  else
    _pcl_bg "$1"
  fi
  _pcl_fg "$2"
  _pcl_out="$_pcl_out $_pcl_x "
  _pcl_pbg=$1
}

# Close the current line of segments with an arrow into the background.
_pcl_close() {
  _pcl_reset
  if [ -n "$_pcl_pbg" ]; then
    _pcl_fg "$_pcl_pbg"
    _pcl_out="$_pcl_out$_pcl_sep"
    _pcl_reset
  fi
  _pcl_pbg=
}

# --------------------------------------------------------------- segments
_pcl_seg_venv() {
  local v=
  if [ -n "${VIRTUAL_ENV:-}" ]; then
    v=${VIRTUAL_ENV##*/}
  elif [ -n "${CONDA_DEFAULT_ENV:-}" ]; then
    v=$CONDA_DEFAULT_ENV
  fi
  [ -n "$v" ] && _pcl_seg "$_pcl_t_VENV_BG" "$_pcl_t_VENV_FG" "$v"
}

_pcl_seg_user() {
  if [ "$_pcl_uid" = 0 ]; then
    _pcl_seg "$_pcl_t_ROOT_USER_BG" "$_pcl_t_USER_FG" "$_pcl_user"
  else
    _pcl_seg "$_pcl_t_USER_BG" "$_pcl_t_USER_FG" "$_pcl_user"
  fi
}

_pcl_seg_host() { _pcl_seg "$_pcl_t_HOST_BG" "$_pcl_t_HOST_FG" "$_pcl_host"; }

_pcl_seg_ssh() {
  if [ -n "${SSH_CLIENT:-}${SSH_TTY:-}" ]; then
    _pcl_seg "$_pcl_t_SSH_BG" "$_pcl_t_SSH_FG" "$_pcl_ssh"
  fi
}

_pcl_seg_cwd() {
  local p=$PWD n=1 i=0 rest part skipped=
  local max=${POWERCLI_CWD_DEPTH:-4}
  case $p in
    "$HOME")
      _pcl_seg "$_pcl_t_HOME_BG" "$_pcl_t_HOME_FG" '~'
      return
      ;;
    "$HOME"/*)
      _pcl_seg "$_pcl_t_HOME_BG" "$_pcl_t_HOME_FG" '~'
      p=${p#"$HOME"/}
      ;;
    /)
      _pcl_seg "$_pcl_t_PATH_BG" "$_pcl_t_CWD_FG" '/'
      return
      ;;
    *) p=${p#/} ;;
  esac
  rest=$p
  while :; do
    case $rest in */*) rest=${rest#*/}; n=$((n + 1)) ;; *) break ;; esac
  done
  rest=$p
  while [ -n "$rest" ]; do
    part=${rest%%/*}
    case $rest in */*) rest=${rest#*/} ;; *) rest= ;; esac
    i=$((i + 1))
    if [ "$max" -gt 0 ] && [ $((n - i)) -ge "$max" ]; then
      if [ -z "$skipped" ]; then
        _pcl_seg "$_pcl_t_PATH_BG" "$_pcl_t_PATH_FG" "$_pcl_ellipsis"
        skipped=1
      fi
      continue
    fi
    if [ "$i" -eq "$n" ]; then
      _pcl_seg "$_pcl_t_PATH_BG" "$_pcl_t_CWD_FG" "$part"
    else
      _pcl_seg "$_pcl_t_PATH_BG" "$_pcl_t_PATH_FG" "$part"
    fi
  done
}

_pcl_seg_readonly() {
  [ -w "$PWD" ] || _pcl_seg "$_pcl_t_READONLY_BG" "$_pcl_t_READONLY_FG" "$_pcl_lock"
}

# Collect git state into _pcl_g_* variables. Returns 1 outside a repo.
_pcl_git_collect() {
  [ -n "$_pcl_has_git" ] || return 1
  local dirs gd cd st line xy uflag=--untracked-files=normal
  dirs=$(git rev-parse --git-dir --git-common-dir 2>/dev/null) || return 1
  gd=${dirs%%$'\n'*}
  cd=${dirs#*$'\n'}
  [ "$POWERCLI_GIT_UNTRACKED" = 0 ] && uflag=--untracked-files=no
  st=$(LC_ALL=C git --no-optional-locks status --porcelain=v2 --branch "$uflag" 2>/dev/null) || return 1

  _pcl_g_head= _pcl_g_oid= _pcl_g_ahead=0 _pcl_g_behind=0 _pcl_g_staged=0
  _pcl_g_notstaged=0 _pcl_g_untracked=0 _pcl_g_conflicted=0 _pcl_g_stash=0
  _pcl_g_state=
  while IFS= read -r line; do
    case $line in
      '# branch.head '*) _pcl_g_head=${line#'# branch.head '} ;;
      '# branch.oid '*) _pcl_g_oid=${line#'# branch.oid '} ;;
      '# branch.ab '*)
        line=${line#'# branch.ab +'}
        _pcl_g_ahead=${line%% *}
        _pcl_g_behind=${line##*-}
        ;;
      [12]' '*)
        xy=${line:2:2}
        case $xy in .?) ;; *) _pcl_g_staged=$((_pcl_g_staged + 1)) ;; esac
        case $xy in ?.) ;; *) _pcl_g_notstaged=$((_pcl_g_notstaged + 1)) ;; esac
        ;;
      'u '*) _pcl_g_conflicted=$((_pcl_g_conflicted + 1)) ;;
      '? '*) _pcl_g_untracked=$((_pcl_g_untracked + 1)) ;;
    esac
  done <<EOF
$st
EOF
  if [ -r "$cd/logs/refs/stash" ]; then
    _pcl_g_stash=0
    while IFS= read -r line; do _pcl_g_stash=$((_pcl_g_stash + 1)); done <"$cd/logs/refs/stash"
  fi
  if [ -d "$gd/rebase-merge" ] || [ -d "$gd/rebase-apply" ]; then
    _pcl_g_state=REBASE
  elif [ -f "$gd/MERGE_HEAD" ]; then
    _pcl_g_state=MERGE
  elif [ -f "$gd/CHERRY_PICK_HEAD" ]; then
    _pcl_g_state=PICK
  elif [ -f "$gd/REVERT_HEAD" ]; then
    _pcl_g_state=REVERT
  elif [ -f "$gd/BISECT_LOG" ]; then
    _pcl_g_state=BISECT
  fi
  return 0
}

_pcl_git_render() {
  local label fg bg
  if [ "$_pcl_g_head" = '(detached)' ]; then
    label="$_pcl_detached$(printf '%.7s' "$_pcl_g_oid")"
  else
    label="$_pcl_branch$_pcl_g_head"
  fi
  if [ $((_pcl_g_staged + _pcl_g_notstaged + _pcl_g_untracked + _pcl_g_conflicted)) -gt 0 ]; then
    fg=$_pcl_t_GIT_DIRTY_FG bg=$_pcl_t_GIT_DIRTY_BG
  else
    fg=$_pcl_t_GIT_CLEAN_FG bg=$_pcl_t_GIT_CLEAN_BG
  fi
  _pcl_seg "$bg" "$fg" "$label"
  [ -n "$_pcl_g_state" ] && _pcl_seg "$_pcl_t_GIT_STATE_BG" "$_pcl_t_GIT_STATE_FG" "$_pcl_g_state"
  [ "$_pcl_g_ahead" -gt 0 ] 2>/dev/null && _pcl_seg "$_pcl_t_GIT_AHEAD_BG" "$_pcl_t_GIT_AHEAD_FG" "$_pcl_g_ahead$_pcl_ahead"
  [ "$_pcl_g_behind" -gt 0 ] 2>/dev/null && _pcl_seg "$_pcl_t_GIT_BEHIND_BG" "$_pcl_t_GIT_BEHIND_FG" "$_pcl_g_behind$_pcl_behind"
  [ "$_pcl_g_staged" -gt 0 ] && _pcl_seg "$_pcl_t_GIT_STAGED_BG" "$_pcl_t_GIT_STAGED_FG" "$_pcl_g_staged$_pcl_staged"
  [ "$_pcl_g_notstaged" -gt 0 ] && _pcl_seg "$_pcl_t_GIT_NOTSTAGED_BG" "$_pcl_t_GIT_NOTSTAGED_FG" "$_pcl_g_notstaged$_pcl_notstaged"
  [ "$_pcl_g_untracked" -gt 0 ] && _pcl_seg "$_pcl_t_GIT_UNTRACKED_BG" "$_pcl_t_GIT_UNTRACKED_FG" "$_pcl_g_untracked$_pcl_untracked"
  [ "$_pcl_g_conflicted" -gt 0 ] && _pcl_seg "$_pcl_t_GIT_CONFLICTED_BG" "$_pcl_t_GIT_CONFLICTED_FG" "$_pcl_g_conflicted$_pcl_conflicted"
  [ "$_pcl_g_stash" -gt 0 ] && _pcl_seg "$_pcl_t_GIT_STASH_BG" "$_pcl_t_GIT_STASH_FG" "$_pcl_g_stash$_pcl_stash"
  return 0
}

_pcl_seg_git() { _pcl_git_collect && _pcl_git_render; return 0; }

_pcl_seg_jobs() {
  local n=0 j
  if [ -n "${ZSH_VERSION:-}" ]; then
    eval 'n=${#jobstates}'
  else
    for j in $(jobs -p); do n=$((n + 1)); done
  fi
  [ "$n" -gt 0 ] && _pcl_seg "$_pcl_t_JOBS_BG" "$_pcl_t_JOBS_FG" "$_pcl_jobs $n"
  return 0
}

_pcl_seg_time() { _pcl_seg "$_pcl_t_TIME_BG" "$_pcl_t_TIME_FG" "$(date +%H:%M:%S)"; }

_pcl_seg_exit() {
  [ "$_pcl_ec" != 0 ] && _pcl_seg "$_pcl_t_CMD_FAILED_BG" "$_pcl_t_CMD_FAILED_FG" "$_pcl_fail $_pcl_ec"
  return 0
}

_pcl_seg_root() {
  local sym='$'
  [ "$_pcl_uid" = 0 ] && sym='#'
  if [ "$POWERCLI_NEWLINE" = 1 ] && [ -n "$_pcl_pbg" ]; then
    _pcl_close
    _pcl_out="$_pcl_out
"
  fi
  if [ "$_pcl_ec" = 0 ]; then
    _pcl_seg "$_pcl_t_CMD_PASSED_BG" "$_pcl_t_CMD_PASSED_FG" "$sym"
  else
    _pcl_seg "$_pcl_t_CMD_FAILED_BG" "$_pcl_t_CMD_FAILED_FG" "$sym"
  fi
}

# Build the prompt for the current state into $_pcl_out.
_pcl_build() {
  local rest s
  _pcl_out= _pcl_pbg=
  rest="$POWERCLI_SEGMENTS "
  while [ -n "$rest" ]; do
    s=${rest%% *}
    rest=${rest#* }
    case $s in
      venv | user | host | ssh | cwd | readonly | git | jobs | time | exit | root) "_pcl_seg_$s" ;;
    esac
  done
  _pcl_close
  _pcl_out="$_pcl_out "
}

# The prompt hook. Must run first in PROMPT_COMMAND so that $? is intact.
_pcl_prompt() {
  _pcl_ec=$?
  if [ -n "${POWERCLI_DISABLE:-}" ]; then
    _pcl_ps1='\$ '
    [ -n "${ZSH_VERSION:-}" ] && _pcl_ps1='%# '
    return $_pcl_ec
  fi
  _pcl_build
  _pcl_ps1=$_pcl_out
  return $_pcl_ec
}

# Re-read config and theme (called by the `powercli` wrapper below).
_pcl_reload() {
  _pcl_load_config
  _pcl_load_theme "$POWERCLI_THEME"
  _pcl_set_glyphs
}

# ------------------------------------------------------------------- init
_pcl_has_git=
command -v git >/dev/null 2>&1 && _pcl_has_git=1
_pcl_uid=$(id -u 2>/dev/null)
_pcl_user=${USER:-$(id -un 2>/dev/null)}
_pcl_host=$(hostname -s 2>/dev/null || hostname 2>/dev/null)
_pcl_host=${_pcl_host%%.*}
_pcl_reload

if [ "$_pcl_mode" = preview ]; then
  # Render a representative sample prompt (used by `powercli theme list`).
  [ -n "${2:-}" ] && _pcl_load_theme "$2"
  _pcl_out= _pcl_pbg=
  _pcl_seg "$_pcl_t_USER_BG" "$_pcl_t_USER_FG" 'you'
  _pcl_seg "$_pcl_t_HOST_BG" "$_pcl_t_HOST_FG" 'mac'
  _pcl_seg "$_pcl_t_HOME_BG" "$_pcl_t_HOME_FG" '~'
  _pcl_seg "$_pcl_t_PATH_BG" "$_pcl_t_PATH_FG" 'code'
  _pcl_seg "$_pcl_t_PATH_BG" "$_pcl_t_CWD_FG" 'project'
  _pcl_g_head=main _pcl_g_oid= _pcl_g_ahead=1 _pcl_g_behind=0 _pcl_g_staged=2
  _pcl_g_notstaged=1 _pcl_g_untracked=3 _pcl_g_conflicted=0 _pcl_g_stash=1 _pcl_g_state=
  _pcl_git_render
  _pcl_seg "$_pcl_t_CMD_PASSED_BG" "$_pcl_t_CMD_PASSED_FG" '$'
  _pcl_close
  printf '%s\n' "$_pcl_out"
  unset _pcl_mode
  return 0 2>/dev/null || exit 0
fi

[ "$_pcl_mode" = lib ] && return 0

# Shell wrapper so `powercli theme set …` takes effect in the current shell.
powercli() {
  command powercli "$@"
  local r=$?
  case "${1:-}" in theme | config | glyphs | reset) _pcl_reload ;; esac
  return $r
}

if [ -n "${ZSH_VERSION:-}" ]; then
  setopt prompt_subst
  autoload -Uz add-zsh-hook
  add-zsh-hook -d precmd _pcl_prompt 2>/dev/null
  add-zsh-hook precmd _pcl_prompt
  PROMPT='${_pcl_ps1}'
  # zsh shows its own virtualenv prefix otherwise
  VIRTUAL_ENV_DISABLE_PROMPT=1
else
  shopt -s promptvars 2>/dev/null
  case ";${PROMPT_COMMAND:-};" in
    *";_pcl_prompt;"*) ;;
    *) PROMPT_COMMAND="_pcl_prompt${PROMPT_COMMAND:+;$PROMPT_COMMAND}" ;;
  esac
  PS1='${_pcl_ps1}'
  VIRTUAL_ENV_DISABLE_PROMPT=1
fi
export VIRTUAL_ENV_DISABLE_PROMPT
unset _pcl_mode
