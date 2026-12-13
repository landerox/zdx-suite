#!/usr/bin/env zsh
# =============================================================================
# ZDX Demo: real menus and two read-only actions inside a recording workspace
# =============================================================================
#
# Loaded by a demo tape after record.zsh creates the isolated environment.
# Safe to source; defines private session and completion helpers only.
#

if [[ -n "${_ZDX_DEMO_SESSION_SOURCED:-}" ]] && (( ${+functions[_zdx_demo_session]} )); then
  return 0 2>/dev/null || exit 0
fi

_zdx_demo_session() {
  [[ -n "${ZDX_DEMO_ROOT:-}" && -d "$ZDX_DEMO_ROOT" \
    && ! -L "$ZDX_DEMO_ROOT" && -O "$ZDX_DEMO_ROOT" \
    && "$HOME" == "$ZDX_DEMO_ROOT/home" \
    && "$ZDOTDIR" == "$ZDX_DEMO_ROOT/zdotdir" \
    && "$TMPDIR" == "$ZDX_DEMO_ROOT/tmp" ]] || return 1
  # The recorder names the one System action of the tour.
  case "${ZDX_DEMO_SYSTEM_ACTION:-}" in
    sys-info|sys-health) ;;
    *) return 1 ;;
  esac
  typeset -g _ZDX_DEMO_SYSTEM_ACTION="$ZDX_DEMO_SYSTEM_ACTION"
  typeset -ga _ZDX_DEMO_ACTIONS=()
  typeset -gi _ZDX_DEMO_RETURNS=0
  builtin source "$ZDX_DEMO_SOURCE_ROOT/functions.zsh" || return
  builtin source "$ZDX_DEMO_SOURCE_ROOT/functions/sys-menu.zsh" || return
  builtin source "$ZDX_DEMO_SOURCE_ROOT/functions/dev-menu.zsh" || return
  builtin source "$ZDX_DEMO_SOURCE_ROOT/functions/zdx-menu.zsh" || return
  # Rows, previews, and headers are real. Only two actions can run, both
  # read-only and in the private demo project: the tour's System action
  # (sys-info or sys-health) and the project's health check. Everything else
  # is denied.
  functions[_zdx_demo_sys_dispatch]=$functions[_sys_dispatch]
  functions[_zdx_demo_dev_dispatch]=$functions[_dev_dispatch]
  _sys_dispatch() {
    _zdx_demo_allowed "$_ZDX_DEMO_SYSTEM_ACTION" "$@" || return $?
    _zdx_demo_sys_dispatch "$@" || return $?
    _ZDX_DEMO_ACTIONS+=("$1")
  }
  _dev_dispatch() {
    _zdx_demo_allowed dev-check-health "$@" || return $?
    _zdx_demo_dev_dispatch "$@" || return $?
    _ZDX_DEMO_ACTIONS+=("$1")
  }
  _zdx_dispatch_suite() {
    (( $# == 1 )) || { _zdx_demo_deny; return $?; }
    case "$1" in
      sys) sys-menu ;;
      dev) dev-menu ;;
      *) _zdx_demo_deny ;;
    esac
  }
  builtin cd -- "$ZDX_DEMO_ROOT/home/workspace/zdx-demo" || return
  PROMPT='%F{blue}%~%f %F{green}❯%f '
  RPROMPT=''
  HISTFILE=''
  print -r -- DEMO_READY
}

# Allows exactly one argument-free action, and only in the demo project.
# Usage: _zdx_demo_allowed <action> <dispatched arguments...>
_zdx_demo_allowed() {
  local action="$1"
  shift
  [[ $# == 1 && "$1" == "$action" \
    && "$PWD" == "$ZDX_DEMO_ROOT/home/workspace/zdx-demo" ]] && return 0
  _zdx_demo_deny
}

_zdx_demo_deny() {
  print -r -- denied > "$ZDX_DEMO_ROOT/action.denied"
  print -u2 -r -- 'demo: this action is disabled during recording.'
  return 99
}

# Cancellation also returns zero. Only a successfully dispatched action in
# the right position can advance the tour.
_zdx_demo_check() {
  emulate -L zsh
  (( $1 == 0 )) || return "$1"
  local -a expected=("$_ZDX_DEMO_SYSTEM_ACTION" dev-check-health)
  local -i next=$(( _ZDX_DEMO_RETURNS + 1 ))
  (( next <= ${#expected} && ${#_ZDX_DEMO_ACTIONS} == next )) || return 1
  [[ "${_ZDX_DEMO_ACTIONS[next]}" == "${expected[next]}" ]] || return 1
  _ZDX_DEMO_RETURNS=$next
}

_zdx_demo_finish() {
  (( _ZDX_DEMO_RETURNS == 2 && ${#_ZDX_DEMO_ACTIONS} == 2 )) || return 1
  [[ ! -e "$ZDX_DEMO_ROOT/action.denied" && ! -L "$ZDX_DEMO_ROOT/action.denied" ]] || return 1
  print -r -- 0 > "$ZDX_DEMO_ROOT/session.complete"
  print -r -- DEMO_COMPLETE
}

typeset -g _ZDX_DEMO_SESSION_SOURCED=1
typeset -g +x _ZDX_DEMO_SESSION_SOURCED
